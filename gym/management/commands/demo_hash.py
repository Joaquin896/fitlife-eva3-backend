"""
Evidencia de que las contraseñas NO se guardan en texto plano.

    python manage.py demo_hash ana
"""
from django.contrib.auth import get_user_model
from django.contrib.auth.hashers import identify_hasher
from django.core.management.base import BaseCommand, CommandError


class Command(BaseCommand):
    help = "Muestra cómo se almacena la contraseña de un usuario (algoritmo, parámetros, salt y hash)."

    def add_arguments(self, parser):
        parser.add_argument("username")

    def handle(self, *args, **opts):
        User = get_user_model()
        try:
            u = User.objects.get(username=opts["username"])
        except User.DoesNotExist:
            raise CommandError("Usuario no existe.")
        encoded = u.password
        hasher = identify_hasher(encoded)
        info = hasher.safe_summary(encoded)  # Django enmascara salt y hash
        self.stdout.write(self.style.MIGRATE_HEADING(f"Usuario: {u.username}"))
        self.stdout.write(f"Valor guardado en auth_user.password ({len(encoded)} caracteres):")
        self.stdout.write(f"  {encoded[:40]}…")
        self.stdout.write(f"Algoritmo: {hasher.algorithm}")
        for clave, valor in info.items():
            self.stdout.write(f"  {clave}: {valor}")
        self.stdout.write(
            "Formato: <algoritmo>$<parámetros>$<salt>$<hash>. El salt es aleatorio por usuario, "
            "así dos usuarios con la misma clave tienen hashes distintos."
        )
