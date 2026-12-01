#!/bin/bash
# =============================================================================
# FitLife · EVA 4 · Despliegue completo en AWS Academy (Learner Lab) con AWS CLI
#
#   Navegador ─► EC2 FRONTEND (React/Nginx) ─HTTPS─► API GATEWAY (HTTP API, throttling 2/5)
#                                                        │  + cabecera X-Origin-Verify
#                                                        ▼
#                         S3 (estáticos/comprobantes) ◄─ EC2 BACKEND (DRF/Gunicorn/Nginx)
#                                                        │ TLS verify-full, SG solo desde backend
#                                                        ▼
#                                                  RDS PostgreSQL (cifrado KMS, backups 7 días)
#   CloudWatch (métricas, alarmas, dashboard, logs) ─► SNS (correo)
#   EventBridge rate(7 hours) ─► Lambda ─► snapshot RDS + aviso SNS
#
# Uso (desde la terminal del Learner Lab o AWS CloudShell, en la raíz del repo):
#   bash deploy/aws/desplegar.sh            # todo
#   bash deploy/aws/desplegar.sh resumen    # solo mostrar URLs e IDs
#   bash deploy/aws/desplegar.sh <paso>     # red|s3|secretos|rds|ips|apigw|backend|frontend|monitoreo|respaldo
#
# Es re-ejecutable: cada paso busca primero el recurso por nombre/etiqueta.
# Los IDs quedan en deploy/aws/estado.env (no se sube a git).
# =============================================================================
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=/dev/null
source "$DIR/config.env"
ESTADO="$DIR/estado.env"
touch "$ESTADO"
# shellcheck source=/dev/null
source "$ESTADO"
export AWS_DEFAULT_REGION="$AWS_REGION" AWS_PAGER=""

P="$PROYECTO"
SSM_PREFIX="/$P"
TAG="ResourceType=%s,Tags=[{Key=Name,Value=%s},{Key=Proyecto,Value=$P}]"

log() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
ok()  { printf '    \033[32m✔ %s\033[0m\n' "$*"; }
warn(){ printf '    \033[33m⚠ %s\033[0m\n' "$*"; }
guardar() {  # guardar CLAVE valor  -> persiste en estado.env
  sed -i "/^$1=/d" "$ESTADO"; echo "$1=$2" >> "$ESTADO"; printf -v "$1" '%s' "$2"
}

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
LAB_ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/${LAB_ROLE_NAME}"
BUCKET="${P}-estaticos-${ACCOUNT_ID}"
DB_ID="${P}-db"

# -----------------------------------------------------------------------------
paso_red() {
  log "1. Red y Security Groups (VPC por defecto)"
  VPC_ID=$(aws ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text)
  guardar VPC_ID "$VPC_ID"

  sg() {  # sg <nombre> <descripción>
    local id
    id=$(aws ec2 describe-security-groups --filters Name=group-name,Values="$1" Name=vpc-id,Values="$VPC_ID" \
         --query 'SecurityGroups[0].GroupId' --output text)
    if [ "$id" = "None" ]; then
      id=$(aws ec2 create-security-group --group-name "$1" --description "$2" --vpc-id "$VPC_ID" \
           --tag-specifications "$(printf "$TAG" security-group "$1")" --query GroupId --output text)
    fi
    echo "$id"
  }
  permitir() {  # permitir <sg> <puerto> cidr|sg <origen>
    local arg
    if [ "$3" = cidr ]; then arg="IpRanges=[{CidrIp=$4}]"; else arg="UserIdGroupPairs=[{GroupId=$4}]"; fi
    aws ec2 authorize-security-group-ingress --group-id "$1" \
      --ip-permissions "IpProtocol=tcp,FromPort=$2,ToPort=$2,$arg" >/dev/null 2>&1 || true
  }

  SG_FRONT=$(sg "${P}-frontend-sg" "FitLife frontend: HTTP publico y SSH")
  SG_BACK=$(sg "${P}-backend-sg" "FitLife backend DRF: HTTP (API Gateway) y SSH")
  SG_RDS=$(sg "${P}-rds-sg" "FitLife RDS: PostgreSQL 5432 SOLO desde el backend")
  permitir "$SG_FRONT" 80 cidr 0.0.0.0/0
  permitir "$SG_FRONT" 22 cidr "$SSH_CIDR"
  # API Gateway (HTTP API, integración pública) llega desde IPs de AWS no fijas, por eso
  # 80 queda abierto; el backend rechaza /api/ sin la cabecera secreta del Gateway.
  permitir "$SG_BACK" 80 cidr 0.0.0.0/0
  permitir "$SG_BACK" 22 cidr "$SSH_CIDR"
  permitir "$SG_RDS" 5432 sg "$SG_BACK"   # ← sin 0.0.0.0/0: solo la EC2 backend
  guardar SG_FRONT "$SG_FRONT"; guardar SG_BACK "$SG_BACK"; guardar SG_RDS "$SG_RDS"
  ok "frontend=$SG_FRONT backend=$SG_BACK rds=$SG_RDS"
}

# -----------------------------------------------------------------------------
paso_s3() {
  log "2. Bucket S3 $BUCKET (SSE-S3, versionado, solo static/ es de lectura pública)"
  if ! aws s3api head-bucket --bucket "$BUCKET" 2>/dev/null; then
    if [ "$AWS_REGION" = us-east-1 ]; then
      aws s3api create-bucket --bucket "$BUCKET" >/dev/null
    else
      aws s3api create-bucket --bucket "$BUCKET" --create-bucket-configuration LocationConstraint="$AWS_REGION" >/dev/null
    fi
  fi
  aws s3api put-bucket-encryption --bucket "$BUCKET" --server-side-encryption-configuration \
    '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"},"BucketKeyEnabled":true}]}'
  aws s3api put-bucket-versioning --bucket "$BUCKET" --versioning-configuration Status=Enabled
  aws s3api put-bucket-ownership-controls --bucket "$BUCKET" \
    --ownership-controls 'Rules=[{ObjectOwnership=BucketOwnerEnforced}]'   # ACLs desactivadas
  # Block Public Access: se bloquean ACLs públicas; se permite UNA política pública acotada a static/*
  aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration \
    BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=false,RestrictPublicBuckets=false
  cat > /tmp/${P}-bucket-policy.json <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "LecturaPublicaSoloEstaticos",
      "Effect": "Allow",
      "Principal": "*",
      "Action": "s3:GetObject",
      "Resource": "arn:aws:s3:::${BUCKET}/static/*"
    },
    {
      "Sid": "DenegarTraficoSinTLS",
      "Effect": "Deny",
      "Principal": "*",
      "Action": "s3:*",
      "Resource": ["arn:aws:s3:::${BUCKET}", "arn:aws:s3:::${BUCKET}/*"],
      "Condition": {"Bool": {"aws:SecureTransport": "false"}}
    }
  ]
}
EOF
  aws s3api put-bucket-policy --bucket "$BUCKET" --policy "file:///tmp/${P}-bucket-policy.json"
  aws s3api put-bucket-cors --bucket "$BUCKET" --cors-configuration \
    '{"CORSRules":[{"AllowedMethods":["GET","HEAD"],"AllowedOrigins":["*"],"AllowedHeaders":["*"],"MaxAgeSeconds":3600}]}'
  # Ciclo de vida: versiones antiguas se eliminan a los 30 días (controla costos)
  aws s3api put-bucket-lifecycle-configuration --bucket "$BUCKET" --lifecycle-configuration \
    '{"Rules":[{"ID":"versiones-antiguas","Status":"Enabled","Filter":{},"NoncurrentVersionExpiration":{"NoncurrentDays":30}}]}'
  guardar BUCKET "$BUCKET"
  ok "s3://$BUCKET listo"
}

# -----------------------------------------------------------------------------
paso_secretos() {
  log "3. Secretos aleatorios en SSM Parameter Store (SecureString)"
  crear_param() {  # crear_param nombre valor
    if aws ssm get-parameter --name "$SSM_PREFIX/$1" >/dev/null 2>&1; then
      ok "$SSM_PREFIX/$1 ya existe (no se cambia)"
    else
      aws ssm put-parameter --name "$SSM_PREFIX/$1" --type SecureString --value "$2" \
        --tags Key=Proyecto,Value="$P" >/dev/null
      ok "$SSM_PREFIX/$1 creado"
    fi
  }
  crear_param db_password "$(openssl rand -hex 20)"
  crear_param django_secret_key "$(openssl rand -base64 60 | tr -d '\n/+=')"
  crear_param api_gateway_secret "$(openssl rand -hex 24)"
  crear_param admin_password "Adm-$(openssl rand -hex 6)!"
  warn "Clave del usuario admin: aws ssm get-parameter --name $SSM_PREFIX/admin_password --with-decryption --query Parameter.Value --output text"
}
ssm_valor() { aws ssm get-parameter --name "$SSM_PREFIX/$1" --with-decryption --query Parameter.Value --output text; }

# -----------------------------------------------------------------------------
paso_rds() {
  log "4. RDS PostgreSQL $DB_ID (cifrado en reposo, privado, backups 7 días)"
  if aws rds describe-db-instances --db-instance-identifier "$DB_ID" >/dev/null 2>&1; then
    ok "ya existe"
  else
    aws rds create-db-instance \
      --db-instance-identifier "$DB_ID" \
      --engine postgres \
      --db-instance-class "$DB_INSTANCE_CLASS" \
      --allocated-storage 20 --storage-type gp3 \
      --db-name fitlife \
      --master-username fitlife_admin \
      --master-user-password "$(ssm_valor db_password)" \
      --vpc-security-group-ids "$SG_RDS" \
      --no-publicly-accessible \
      --storage-encrypted \
      --backup-retention-period 7 \
      --preferred-backup-window 07:00-07:30 \
      --copy-tags-to-snapshot \
      --enable-cloudwatch-logs-exports postgresql \
      --no-multi-az --no-deletion-protection \
      --tags Key=Name,Value="$DB_ID" Key=Proyecto,Value="$P" >/dev/null
    ok "creación solicitada (tarda ~10 min)"
  fi
}

# -----------------------------------------------------------------------------
paso_ips() {
  log "5. Elastic IPs (direcciones fijas para frontend y backend)"
  eip() {
    local id
    id=$(aws ec2 describe-addresses --filters Name=tag:Name,Values="$1" --query 'Addresses[0].AllocationId' --output text)
    [ "$id" = "None" ] && id=$(aws ec2 allocate-address --domain vpc \
        --tag-specifications "$(printf "$TAG" elastic-ip "$1")" --query AllocationId --output text)
    echo "$id"
  }
  EIP_BACK_ID=$(eip "${P}-backend-eip");  EIP_FRONT_ID=$(eip "${P}-frontend-eip")
  EIP_BACK=$(aws ec2 describe-addresses --allocation-ids "$EIP_BACK_ID" --query 'Addresses[0].PublicIp' --output text)
  EIP_FRONT=$(aws ec2 describe-addresses --allocation-ids "$EIP_FRONT_ID" --query 'Addresses[0].PublicIp' --output text)
  guardar EIP_BACK_ID "$EIP_BACK_ID"; guardar EIP_FRONT_ID "$EIP_FRONT_ID"
  guardar EIP_BACK "$EIP_BACK"; guardar EIP_FRONT "$EIP_FRONT"
  ok "backend=$EIP_BACK frontend=$EIP_FRONT"
}

# -----------------------------------------------------------------------------
paso_apigw() {
  log "6. API Gateway HTTP API → backend, throttling rate=$THROTTLE_RATE burst=$THROTTLE_BURST"
  API_ID=$(aws apigatewayv2 get-apis --query "Items[?Name=='${P}-api'].ApiId | [0]" --output text)
  CORS="AllowOrigins=http://${EIP_FRONT},AllowMethods=GET,POST,PUT,PATCH,DELETE,OPTIONS,AllowHeaders=authorization,content-type,MaxAge=600"
  if [ "$API_ID" = "None" ]; then
    API_ID=$(aws apigatewayv2 create-api --name "${P}-api" --protocol-type HTTP \
      --description "FitLife API (Django REST Framework en EC2)" \
      --cors-configuration "$CORS" --tags Proyecto="$P" --query ApiId --output text)
  else
    aws apigatewayv2 update-api --api-id "$API_ID" --cors-configuration "$CORS" >/dev/null
  fi

  GW_SECRET=$(ssm_valor api_gateway_secret)
  INT_ID=$(aws apigatewayv2 get-integrations --api-id "$API_ID" --query 'Items[0].IntegrationId' --output text)
  if [ "$INT_ID" = "None" ]; then
    INT_ID=$(aws apigatewayv2 create-integration --api-id "$API_ID" \
      --integration-type HTTP_PROXY --integration-method ANY \
      --integration-uri "http://${EIP_BACK}/api/{proxy}" \
      --payload-format-version 1.0 --timeout-in-millis 29000 \
      --request-parameters "{\"overwrite:header.X-Origin-Verify\":\"${GW_SECRET}\"}" \
      --query IntegrationId --output text)
  else
    aws apigatewayv2 update-integration --api-id "$API_ID" --integration-id "$INT_ID" \
      --integration-uri "http://${EIP_BACK}/api/{proxy}" \
      --request-parameters "{\"overwrite:header.X-Origin-Verify\":\"${GW_SECRET}\"}" >/dev/null
  fi

  ROUTE=$(aws apigatewayv2 get-routes --api-id "$API_ID" --query "Items[?RouteKey=='ANY /api/{proxy+}'].RouteId | [0]" --output text)
  [ "$ROUTE" = "None" ] && aws apigatewayv2 create-route --api-id "$API_ID" \
      --route-key 'ANY /api/{proxy+}' --target "integrations/$INT_ID" >/dev/null

  if aws apigatewayv2 get-stage --api-id "$API_ID" --stage-name '$default' >/dev/null 2>&1; then
    aws apigatewayv2 update-stage --api-id "$API_ID" --stage-name '$default' \
      --default-route-settings "ThrottlingBurstLimit=${THROTTLE_BURST},ThrottlingRateLimit=${THROTTLE_RATE},DetailedMetricsEnabled=true" >/dev/null
  else
    aws apigatewayv2 create-stage --api-id "$API_ID" --stage-name '$default' --auto-deploy \
      --default-route-settings "ThrottlingBurstLimit=${THROTTLE_BURST},ThrottlingRateLimit=${THROTTLE_RATE},DetailedMetricsEnabled=true" >/dev/null
  fi
  API_URL="https://${API_ID}.execute-api.${AWS_REGION}.amazonaws.com"
  guardar API_ID "$API_ID"; guardar API_URL "$API_URL"
  ok "$API_URL/api/  (directo a la EC2 sin el Gateway => 403)"
}

# -----------------------------------------------------------------------------
ami_ubuntu() {
  aws ec2 describe-images --owners 099720109477 \
    --filters 'Name=name,Values=ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*' Name=state,Values=available \
    --query 'sort_by(Images,&CreationDate)[-1].ImageId' --output text
}
instancia_por_nombre() {
  aws ec2 describe-instances --filters Name=tag:Name,Values="$1" Name=instance-state-name,Values=pending,running,stopping,stopped \
    --query 'Reservations[0].Instances[0].InstanceId' --output text
}
lanzar() {  # lanzar <nombre> <tipo> <sg> <archivo-user-data> <allocation-id>
  local id
  id=$(instancia_por_nombre "$1")
  if [ "$id" = "None" ]; then
    id=$(aws ec2 run-instances --image-id "$(ami_ubuntu)" --instance-type "$2" --key-name "$KEY_NAME" \
      --security-group-ids "$3" --iam-instance-profile Name="$INSTANCE_PROFILE" \
      --metadata-options HttpTokens=required,HttpEndpoint=enabled \
      --block-device-mappings 'DeviceName=/dev/sda1,Ebs={VolumeSize=20,VolumeType=gp3,Encrypted=true}' \
      --user-data "file://$4" --monitoring Enabled=false \
      --tag-specifications "$(printf "$TAG" instance "$1")" "$(printf "$TAG" volume "$1")" \
      --query 'Instances[0].InstanceId' --output text)
    ok "instancia $id creada"
  else
    warn "la instancia $1 ($id) ya existe: no se recrea (para actualizar código use SSH y vuelva a correr el setup)"
  fi
  aws ec2 wait instance-running --instance-ids "$id"
  aws ec2 associate-address --instance-id "$id" --allocation-id "$5" >/dev/null
  echo "$id"
}

paso_backend() {
  log "7. EC2 BACKEND (espera a que RDS esté disponible)"
  aws rds wait db-instance-available --db-instance-identifier "$DB_ID"
  DB_HOST=$(aws rds describe-db-instances --db-instance-identifier "$DB_ID" --query 'DBInstances[0].Endpoint.Address' --output text)
  guardar DB_HOST "$DB_HOST"
  local API_HOST="${API_ID}.execute-api.${AWS_REGION}.amazonaws.com"
  cat > /tmp/${P}-ud-backend.sh <<EOF
#!/bin/bash
export HOME=/root
export REPO_URL='${REPO_URL}' REPO_BRANCH='${REPO_BRANCH}' AWS_REGION='${AWS_REGION}'
export DB_HOST='${DB_HOST}' DB_NAME=fitlife DB_USER=fitlife_admin
export S3_BUCKET='${BUCKET}' SSM_PREFIX='${SSM_PREFIX}'
export CORS_ORIGINS='http://${EIP_FRONT}'
export ALLOWED_HOSTS='${EIP_BACK},${API_HOST},localhost,127.0.0.1'
apt-get update -y && apt-get install -y git
git clone --branch '${REPO_BRANCH}' '${REPO_URL}' /opt/fitlife
bash /opt/fitlife/deploy/backend/setup_backend.sh
EOF
  BACK_ID=$(lanzar "${P}-backend" "$INSTANCE_TYPE_BACKEND" "$SG_BACK" /tmp/${P}-ud-backend.sh "$EIP_BACK_ID" | tail -1)
  guardar BACK_ID "$BACK_ID"
  ok "backend $BACK_ID en http://$EIP_BACK (instalación ~5 min; log /var/log/fitlife-backend.log)"
}

paso_frontend() {
  log "8. EC2 FRONTEND (React + Tailwind compilado con VITE_API_URL=$API_URL)"
  cat > /tmp/${P}-ud-frontend.sh <<EOF
#!/bin/bash
export HOME=/root
export REPO_URL='${REPO_URL}' REPO_BRANCH='${REPO_BRANCH}' API_URL='${API_URL}'
apt-get update -y && apt-get install -y git
git clone --branch '${REPO_BRANCH}' '${REPO_URL}' /opt/fitlife-src
bash /opt/fitlife-src/deploy/frontend/setup_frontend.sh
EOF
  FRONT_ID=$(lanzar "${P}-frontend" "$INSTANCE_TYPE_FRONTEND" "$SG_FRONT" /tmp/${P}-ud-frontend.sh "$EIP_FRONT_ID" | tail -1)
  guardar FRONT_ID "$FRONT_ID"
  ok "frontend $FRONT_ID en http://$EIP_FRONT"
}

# -----------------------------------------------------------------------------
paso_monitoreo() {
  log "9. CloudWatch: SNS, alarmas y dashboard"
  SNS_ARN=$(aws sns create-topic --name "${P}-alertas" --tags Key=Proyecto,Value="$P" --query TopicArn --output text)
  guardar SNS_ARN "$SNS_ARN"
  if [ -n "${ALERTA_EMAIL:-}" ]; then
    aws sns subscribe --topic-arn "$SNS_ARN" --protocol email --notification-endpoint "$ALERTA_EMAIL" >/dev/null
    warn "Confirme la suscripción en el correo $ALERTA_EMAIL (\"AWS Notification - Subscription Confirmation\")"
  else
    warn "ALERTA_EMAIL vacío en config.env: el tópico SNS existe pero sin suscriptores"
  fi

  aws cloudwatch put-metric-alarm --alarm-name "${P}-backend-cpu-alta" \
    --alarm-description "CPU de la EC2 backend sobre 70% por 10 minutos" \
    --namespace AWS/EC2 --metric-name CPUUtilization --dimensions Name=InstanceId,Value="$BACK_ID" \
    --statistic Average --period 300 --evaluation-periods 2 --threshold 70 \
    --comparison-operator GreaterThanThreshold --treat-missing-data missing \
    --alarm-actions "$SNS_ARN" --ok-actions "$SNS_ARN"
  aws cloudwatch put-metric-alarm --alarm-name "${P}-backend-status-check" \
    --alarm-description "La EC2 backend falla el chequeo de estado" \
    --namespace AWS/EC2 --metric-name StatusCheckFailed --dimensions Name=InstanceId,Value="$BACK_ID" \
    --statistic Maximum --period 60 --evaluation-periods 2 --threshold 1 \
    --comparison-operator GreaterThanOrEqualToThreshold --alarm-actions "$SNS_ARN"
  aws cloudwatch put-metric-alarm --alarm-name "${P}-rds-almacenamiento-bajo" \
    --alarm-description "Menos de 2 GB libres en RDS" \
    --namespace AWS/RDS --metric-name FreeStorageSpace --dimensions Name=DBInstanceIdentifier,Value="$DB_ID" \
    --statistic Average --period 300 --evaluation-periods 1 --threshold 2000000000 \
    --comparison-operator LessThanThreshold --alarm-actions "$SNS_ARN"
  aws cloudwatch put-metric-alarm --alarm-name "${P}-api-4xx" \
    --alarm-description "Muchas respuestas 4xx en API Gateway (incluye 429 por throttling)" \
    --namespace AWS/ApiGateway --metric-name 4xx --dimensions Name=ApiId,Value="$API_ID" Name=Stage,Value='$default' \
    --statistic Sum --period 60 --evaluation-periods 1 --threshold 20 \
    --comparison-operator GreaterThanThreshold --treat-missing-data notBreaching --alarm-actions "$SNS_ARN"

  cat > /tmp/${P}-dashboard.json <<EOF
{"widgets":[
 {"type":"metric","x":0,"y":0,"width":12,"height":6,"properties":{"title":"EC2 CPUUtilization (%)","region":"$AWS_REGION","stat":"Average","period":300,
  "metrics":[["AWS/EC2","CPUUtilization","InstanceId","$BACK_ID",{"label":"backend"}],["AWS/EC2","CPUUtilization","InstanceId","$FRONT_ID",{"label":"frontend"}]],
  "annotations":{"horizontal":[{"label":"Umbral alarma","value":70}]}}},
 {"type":"metric","x":12,"y":0,"width":12,"height":6,"properties":{"title":"EC2 red (bytes)","region":"$AWS_REGION","stat":"Sum","period":300,
  "metrics":[["AWS/EC2","NetworkIn","InstanceId","$BACK_ID"],["AWS/EC2","NetworkOut","InstanceId","$BACK_ID"]]}},
 {"type":"metric","x":0,"y":6,"width":12,"height":6,"properties":{"title":"API Gateway: solicitudes, 4xx (429) y 5xx","region":"$AWS_REGION","stat":"Sum","period":60,
  "metrics":[["AWS/ApiGateway","Count","ApiId","$API_ID","Stage","\$default"],["AWS/ApiGateway","4xx","ApiId","$API_ID","Stage","\$default"],["AWS/ApiGateway","5xx","ApiId","$API_ID","Stage","\$default"]]}},
 {"type":"metric","x":12,"y":6,"width":12,"height":6,"properties":{"title":"RDS PostgreSQL","region":"$AWS_REGION","stat":"Average","period":300,
  "metrics":[["AWS/RDS","CPUUtilization","DBInstanceIdentifier","$DB_ID"],["AWS/RDS","DatabaseConnections","DBInstanceIdentifier","$DB_ID",{"yAxis":"right"}]]}},
 {"type":"alarm","x":0,"y":12,"width":24,"height":3,"properties":{"title":"Alarmas FitLife","alarms":[
  "arn:aws:cloudwatch:$AWS_REGION:$ACCOUNT_ID:alarm:${P}-backend-cpu-alta",
  "arn:aws:cloudwatch:$AWS_REGION:$ACCOUNT_ID:alarm:${P}-backend-status-check",
  "arn:aws:cloudwatch:$AWS_REGION:$ACCOUNT_ID:alarm:${P}-rds-almacenamiento-bajo",
  "arn:aws:cloudwatch:$AWS_REGION:$ACCOUNT_ID:alarm:${P}-api-4xx"]}}
]}
EOF
  aws cloudwatch put-dashboard --dashboard-name "${P}-dashboard" --dashboard-body "file:///tmp/${P}-dashboard.json" >/dev/null
  ok "4 alarmas + dashboard ${P}-dashboard"
}

# -----------------------------------------------------------------------------
paso_respaldo() {
  log "10. Respaldos: snapshot manual + Lambda cada 7 horas"
  local SNAP="${P}-manual-$(date +%Y%m%d-%H%M)"
  aws rds create-db-snapshot --db-instance-identifier "$DB_ID" --db-snapshot-identifier "$SNAP" \
    --tags Key=Proyecto,Value="$P" >/dev/null && ok "snapshot manual $SNAP solicitado" || warn "no se pudo crear el snapshot manual"

  local FN="${P}-respaldo-7h" ZIP="/tmp/${P}-lambda.zip"
  python3 -c "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1],'w'); z.write(sys.argv[2],'lambda_function.py'); z.close()" \
    "$ZIP" "$DIR/lambda_respaldo/lambda_function.py"
  local VARS="Variables={DB_INSTANCE_ID=$DB_ID,SNS_TOPIC_ARN=$SNS_ARN,RETENER=8}"
  if aws lambda get-function --function-name "$FN" >/dev/null 2>&1; then
    aws lambda update-function-code --function-name "$FN" --zip-file "fileb://$ZIP" >/dev/null
    aws lambda wait function-updated --function-name "$FN"
    aws lambda update-function-configuration --function-name "$FN" --environment "$VARS" >/dev/null
  else
    aws lambda create-function --function-name "$FN" --runtime python3.12 --handler lambda_function.lambda_handler \
      --role "$LAB_ROLE_ARN" --zip-file "fileb://$ZIP" --timeout 60 --environment "$VARS" \
      --description "Snapshot de RDS cada 7 horas + aviso SNS" --tags Proyecto="$P" >/dev/null
  fi
  aws lambda wait function-active --function-name "$FN"
  LAMBDA_ARN=$(aws lambda get-function --function-name "$FN" --query Configuration.FunctionArn --output text)

  # Preferido: EventBridge Scheduler. Si el Learner Lab no lo permite, regla de EventBridge.
  if aws scheduler get-schedule --name "$FN" >/dev/null 2>&1 || \
     aws scheduler create-schedule --name "$FN" --schedule-expression "rate(7 hours)" \
       --flexible-time-window Mode=OFF --description "Respaldo FitLife cada 7 horas" \
       --target "Arn=$LAMBDA_ARN,RoleArn=$LAB_ROLE_ARN" >/dev/null 2>&1; then
    ok "EventBridge Scheduler: rate(7 hours) → $FN"
  else
    aws events put-rule --name "$FN" --schedule-expression "rate(7 hours)" \
      --description "Respaldo FitLife cada 7 horas" >/dev/null
    aws lambda add-permission --function-name "$FN" --statement-id eventbridge-7h --action lambda:InvokeFunction \
      --principal events.amazonaws.com --source-arn "arn:aws:events:$AWS_REGION:$ACCOUNT_ID:rule/$FN" >/dev/null 2>&1 || true
    aws events put-targets --rule "$FN" --targets "Id=lambda,Arn=$LAMBDA_ARN" >/dev/null
    ok "Regla EventBridge: rate(7 hours) → $FN"
  fi
}

# -----------------------------------------------------------------------------
resumen() {
  # shellcheck source=/dev/null
  source "$ESTADO"
  log "RESUMEN"
  cat <<EOF
  Frontend (React)        http://${EIP_FRONT:-?}/
  API Gateway             ${API_URL:-?}/api/salud/
  Backend directo (403)   http://${EIP_BACK:-?}/api/planes/
  Django Admin            http://${EIP_BACK:-?}/admin/   (usuario admin)
  RDS endpoint            ${DB_HOST:-?}
  Bucket S3               s3://${BUCKET}
  Dashboard CloudWatch    https://${AWS_REGION}.console.aws.amazon.com/cloudwatch/home?region=${AWS_REGION}#dashboards/dashboard/${P}-dashboard

  Probar el rate limit:   bash deploy/aws/probar_rate_limit.sh
  Clave admin:            aws ssm get-parameter --name ${SSM_PREFIX}/admin_password --with-decryption --query Parameter.Value --output text
EOF
}

case "${1:-todo}" in
  todo)
    paso_red; paso_s3; paso_secretos; paso_rds; paso_ips; paso_apigw
    paso_backend; paso_frontend; paso_monitoreo; paso_respaldo; resumen ;;
  red) paso_red ;; s3) paso_s3 ;; secretos) paso_secretos ;; rds) paso_rds ;; ips) paso_ips ;;
  apigw) paso_apigw ;; backend) paso_backend ;; frontend) paso_frontend ;;
  monitoreo) paso_monitoreo ;; respaldo) paso_respaldo ;; resumen) resumen ;;
  *) echo "Paso desconocido: $1"; exit 1 ;;
esac
