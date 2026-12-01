"""Autenticación JWT (djangorestframework-simplejwt)."""
from rest_framework import serializers, status
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.response import Response
from rest_framework.throttling import ScopedRateThrottle
from rest_framework.views import APIView
from rest_framework_simplejwt.exceptions import TokenError
from rest_framework_simplejwt.serializers import TokenObtainPairSerializer
from rest_framework_simplejwt.tokens import RefreshToken
from rest_framework_simplejwt.views import TokenObtainPairView, TokenRefreshView

from .permissions import es_personal


class FitLifeTokenSerializer(TokenObtainPairSerializer):
    """Agrega datos NO sensibles al payload del token (el JWT va firmado, no cifrado)."""

    @classmethod
    def get_token(cls, user):
        token = super().get_token(user)
        token["username"] = user.username
        token["es_personal"] = es_personal(user)
        token["es_socio"] = hasattr(user, "socio")
        return token


class LoginJWTView(TokenObtainPairView):
    """POST {username, password} -> {access, refresh}. Limitado a 10 intentos/min por IP."""
    serializer_class = FitLifeTokenSerializer
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "login"


class RefreshJWTView(TokenRefreshView):
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "login"


class LogoutSerializer(serializers.Serializer):
    refresh = serializers.CharField()


class LogoutJWTView(APIView):
    """Invalida (blacklist) el refresh token: ya no podrá generar nuevos access tokens."""
    permission_classes = [IsAuthenticated]

    def post(self, request):
        s = LogoutSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        try:
            RefreshToken(s.validated_data["refresh"]).blacklist()
        except TokenError:
            return Response({"detail": "Token inválido o ya revocado."}, status=status.HTTP_400_BAD_REQUEST)
        return Response(status=status.HTTP_205_RESET_CONTENT)


__all__ = ["LoginJWTView", "RefreshJWTView", "LogoutJWTView", "AllowAny"]
