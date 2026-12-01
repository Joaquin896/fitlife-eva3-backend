"""Middleware de seguridad propio."""
import hmac

from django.conf import settings
from django.http import JsonResponse

RUTAS_LIBRES = ("/api/salud/",)


class SoloViaApiGatewayMiddleware:
    """
    Si API_GATEWAY_SECRET está configurado, toda solicitud a /api/ debe traer la
    cabecera X-Origin-Verify con ese valor. API Gateway la agrega (parameter mapping)
    antes de reenviar al backend, por lo que quien llame directo a la IP de la EC2
    recibe 403 y no puede saltarse el rate limit del Gateway.

    Excepción: usuarios con sesión de Django (login en el propio backend: plantillas
    de recepción, Django Admin, API navegable). Va después de AuthenticationMiddleware,
    que solo resuelve la sesión; los clientes JWT siempre deben pasar por el Gateway.
    """

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        secreto = settings.API_GATEWAY_SECRET
        ruta = request.path
        sesion_django = getattr(request, "user", None) is not None and request.user.is_authenticated
        if secreto and ruta.startswith("/api/") and not ruta.startswith(RUTAS_LIBRES) and not sesion_django:
            recibido = request.headers.get("X-Origin-Verify", "")
            # compare_digest: comparación en tiempo constante (evita timing attacks)
            if not hmac.compare_digest(recibido.encode(), secreto.encode()):
                return JsonResponse(
                    {"detail": "Acceso directo no permitido: use la URL de API Gateway."}, status=403
                )
        return self.get_response(request)
