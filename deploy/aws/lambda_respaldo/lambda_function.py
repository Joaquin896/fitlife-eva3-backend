"""
Lambda: respaldo de RDS cada 7 horas (invocada por EventBridge Scheduler / regla rate(7 hours)).

RDS no tiene un parámetro nativo para respaldar cada 7 horas (los respaldos automáticos
son diarios dentro de la ventana de backup + logs de transacciones para recuperación a un
punto en el tiempo). Esta función complementa ese sistema creando snapshots MANUALES:

  1. Crea un snapshot "fitlife-7h-AAAAMMDD-HHMM" de la instancia.
  2. Borra los snapshots de este mismo proceso que exceden RETENER (los automáticos de
     RDS y otros snapshots manuales no se tocan).
  3. Publica el resultado en el tópico SNS (correo de alerta).

Variables de entorno: DB_INSTANCE_ID, SNS_TOPIC_ARN, RETENER (por defecto 8 ≈ 2,3 días).
"""
import datetime
import os

import boto3

rds = boto3.client("rds")
sns = boto3.client("sns")
PREFIJO = "fitlife-7h-"


def _notificar(asunto: str, mensaje: str) -> None:
    topico = os.environ.get("SNS_TOPIC_ARN")
    if topico:
        sns.publish(TopicArn=topico, Subject=asunto[:100], Message=mensaje)


def lambda_handler(event, context):
    instancia = os.environ["DB_INSTANCE_ID"]
    retener = int(os.environ.get("RETENER", "8"))
    ahora = datetime.datetime.now(datetime.timezone.utc)
    snapshot_id = f"{PREFIJO}{ahora:%Y%m%d-%H%M}"

    try:
        rds.create_db_snapshot(
            DBSnapshotIdentifier=snapshot_id,
            DBInstanceIdentifier=instancia,
            Tags=[{"Key": "creado-por", "Value": "lambda-respaldo-7h"}],
        )

        propios = [
            s for s in rds.describe_db_snapshots(DBInstanceIdentifier=instancia, SnapshotType="manual")["DBSnapshots"]
            if s["DBSnapshotIdentifier"].startswith(PREFIJO) and s.get("SnapshotCreateTime")
        ]
        propios.sort(key=lambda s: s["SnapshotCreateTime"], reverse=True)
        borrados = []
        for s in propios[retener:]:
            rds.delete_db_snapshot(DBSnapshotIdentifier=s["DBSnapshotIdentifier"])
            borrados.append(s["DBSnapshotIdentifier"])

        mensaje = (
            f"Snapshot {snapshot_id} solicitado para {instancia} ({ahora:%Y-%m-%d %H:%M} UTC).\n"
            f"Snapshots antiguos eliminados: {', '.join(borrados) or 'ninguno'}."
        )
        print(mensaje)  # queda en CloudWatch Logs (/aws/lambda/<función>)
        _notificar("FitLife: respaldo RDS OK", mensaje)
        return {"ok": True, "snapshot": snapshot_id, "borrados": borrados}
    except Exception as e:  # se notifica cualquier falla y se relanza para que quede como error
        _notificar("FitLife: FALLÓ el respaldo RDS", f"Instancia {instancia}: {e!r}")
        raise
