# Entorno de desarrollo (Windows, PowerShell)

PostgreSQL 16 en Podman, backend Dart Frog y la app en el emulador Android.

## Requisitos

- Flutter 3.50.0 con FVM (ver `.fvmrc`).
- Podman con su máquina WSL.
- `dart_frog_cli` (`dart pub global activate dart_frog_cli`).
- Android SDK con un emulador.

En cada ventana nueva de PowerShell, desde la raíz del repositorio:

```powershell
$env:Path = "$env:USERPROFILE\fvm\versions\3.50.0\bin;$env:Path"
```

Solo afecta a esa ventana.

## Primera vez: secretos locales

Crea `backend\.env` con claves aleatorias. No sobrescribe uno existente y el
archivo está ignorado por Git.

```powershell
if (-not (Test-Path backend\.env)) {
  function New-Secret {
    $bytes = New-Object byte[] 24
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    -join ($bytes | ForEach-Object { $_.ToString('x2') })
  }
  Get-Content backend\.env.example | ForEach-Object {
    if ($_ -match '^(DATABASE_PASSWORD|JWT_SECRET)=') {
      "$($Matches[1])=$(New-Secret)"
    } else { $_ }
  } | Set-Content backend\.env -Encoding ascii
}
```

El usuario, la contraseña y la base de PostgreSQL quedan fijados al crear el
volumen: cambiarlos después en `.env` no los cambia en la base.

El servidor no arranca sin un `JWT_SECRET` propio de al menos 32 bytes; los que
genera este script sirven. Requisitos y rotación en
[backend/README.md](../backend/README.md#secreto-jwt).

## Volumen de PostgreSQL

Compose no crea el volumen ni lo adivina: `DATABASE_VOLUME` en `backend\.env`
dice cuál usar, y sin ella no arranca. Con la máquina de Podman en marcha:

```powershell
cd backend
dart pub get
dart run tool/database_volume.dart            # solo consulta
dart run tool/database_volume.dart --create   # solo si no hay ninguno
cd ..
```

Copia la línea `DATABASE_VOLUME=…` que muestre en `backend\.env`, **después de
confirmar que ese volumen es de este proyecto**: uno equivocado conecta los datos
de otro. Si hay volúmenes que no reconoce, los enumera y `--create` se niega,
porque empezaría una base vacía; en una instalación nueva añade `--confirm-new`.
Con Docker y
Podman instalados a la vez, indica el motor con `--engine docker` o
`--engine podman`. La herramienta no borra, renombra ni copia volúmenes. Si
una creación falla o tarda demasiado, el volumen puede haberse creado: repite la
consulta antes de seguir.

### Instalación que ya tenía datos

El volumen anterior se llama según la carpeta desde la que se arrancó
(`<carpeta>_pgdata`). No uses `--create`: elige el que ya existe.

1. Haz una copia de la base, fuera del repositorio (contiene datos reales). Con
   el contenedor en marcha (`podman start negociolisto-db`):

   ```powershell
   podman exec negociolisto-db sh -c 'pg_dump -U $POSTGRES_USER -d $POSTGRES_DB -Fc -f /tmp/copia.dump'
   podman cp negociolisto-db:/tmp/copia.dump "$env:USERPROFILE\negociolisto.dump"
   podman exec negociolisto-db rm /tmp/copia.dump
   ```

   No pide contraseña: usa el socket interno del contenedor. Si arrancas en modo
   host con otro `DATABASE_PORT`, añade `-p <puerto>` a `pg_dump`. Sin
   contenedor, identifica primero el volumen (paso 2) y expórtalo:
   `podman volume export <nombre> -o "$env:USERPROFILE\negociolisto.tar"`.
2. Si el contenedor aún existe, pregúntale qué volumen usa:

   ```powershell
   podman inspect negociolisto-db --format '{{range .Mounts}}{{println .Name}}{{end}}'
   ```

   Si no existe, ejecuta la herramienta. Si muestra varios, no elijas por la
   fecha sin comprobarlo: identifica el tuyo antes de seguir.
3. Añade `DATABASE_VOLUME=<nombre>` a `backend\.env`. Deja el usuario, la
   contraseña y la base como estaban: el volumen conserva los de su creación.
4. Si al arrancar avisa de que el nombre `negociolisto-db` ya está en uso, borra
   solo el contenedor anterior (`podman rm -f negociolisto-db`, **sin** `-v`).
   Los datos siguen en el volumen.

Si después `migrate.dart` se detiene por diferencias, el archivo que falla no
cambia nada, pero los anteriores de esa misma ejecución quedan aplicados. Si se
detiene porque las tablas están en otro esquema, no cambia nada. Ver
[backend/README.md](../backend/README.md#base-de-datos-y-migraciones).

Si `--create` se niega porque detecta volúmenes `_pgdata` de otros proyectos,
créalo a mano (solo en una instalación nueva):
`podman volume create negocio_listo_pro_pgdata`.

## Arrancar todo

```powershell
# 1. Máquina de Podman (si ya está en marcha, avisa con un error inofensivo)
podman machine start
podman machine list

# 2. PostgreSQL
podman compose --env-file backend/.env -f compose.yaml -f compose.podman-hostnet.yaml up -d
podman ps --filter name=negociolisto-db    # esperar "(healthy)"

# 3. Migraciones
cd backend
dart pub get
dart run tool/migrate.dart

# 4. Solo la primera vez: administrador de plataforma (pide la contraseña)
dart run tool/platform_admin.dart create --name "Tu nombre" --email tu@correo.com

# 5. Backend (terminal interactiva; queda en primer plano)
dart_frog dev
```

Solo en una base de desarrollo **nueva** y si quieres datos de ejemplo:
`dart run tool/migrate.dart --seed-demo`. No lo uses sobre datos reales.

Si tu `backend\.env` es anterior, borra de él `BOOTSTRAP_SUPER_ADMIN` y
`SUPER_ADMIN_*`: ya no se usan. Rotación y recuperación en
[backend/README.md](../backend/README.md#administrador-de-plataforma).

Si `dart_frog dev` no funciona en la terminal (necesita una interactiva):

```powershell
dart_frog build
dart build/bin/server.dart    # desde backend\
```

## Comprobar

En otra ventana:

```powershell
Invoke-RestMethod http://127.0.0.1:8080/health

# PostgreSQL y backend deben escuchar solo en 127.0.0.1
Get-NetTCPConnection -State Listen -LocalPort 5432,8080 |
  Select-Object LocalAddress, LocalPort
```

Conexión autenticada y estado de las migraciones, desde `backend\`, sin escribir
nada en la base:

```powershell
dart run tool/check_database.dart
```

## App en el emulador

```powershell
flutter devices
flutter run -d emulator-5554 --dart-define=API_BASE_URL=http://10.0.2.2:8080
```

`10.0.2.2` es el loopback del equipo visto desde el emulador. Un teléfono por USB
puede usar `adb reverse tcp:8080 tcp:8080` y `http://127.0.0.1:8080`. No exponga
el backend en la red local.

El inicio de sesión de la app todavía es local (NLP-003).

## Pruebas

```powershell
flutter analyze
flutter test

cd backend
dart analyze
dart test                 # requiere PostgreSQL en marcha
dart test --run-skipped   # ejecuta también los defectos conocidos (deben fallar)
```

Las pruebas de integración crean bases `negociolisto_test_*`, borran solo esas y
se niegan a ejecutarse si `DATABASE_HOST` no es local.

## Apagar sin perder datos

1. `Ctrl+C` en la ventana del backend.
2. Detener el contenedor:

   ```powershell
   podman compose --env-file backend/.env -f compose.yaml -f compose.podman-hostnet.yaml stop
   ```

3. Solo si ningún otro proyecto usa Podman: `podman machine stop`.

**No use `down -v`, `podman volume rm` ni `podman system prune`:** borran datos,
incluidos los de otros proyectos.

## Problema de red de Podman en este equipo

`podman compose up` sin el archivo adicional falla con
`netavark: Must provide a valid firewall backend, got iptables`. En la VM,
`/etc/containers/containers.conf.d/99-firewall.conf` fuerza `iptables`, que
netavark 2.0 no admite.

`compose.podman-hostnet.yaml` lo evita: usa la red de la VM, escucha solo en
loopback y exige contraseña (`docker/postgres/pg_hba.conf`). Sin esas reglas,
la imagen confía en las conexiones locales sin contraseña.

### Plan de corrección (pendiente de autorización; no ejecutado)

1. Anotar qué proyectos usan Podman y detener sus contenedores.
2. Averiguar quién creó `99-firewall.conf` y por qué.
3. Exportar la máquina o respaldar los volúmenes.
4. Renombrar el archivo a `99-firewall.conf.bak` (no borrarlo).
5. Reiniciar la máquina y probar una red puente con un contenedor temporal.
6. Recrear este contenedor solo con `compose.yaml`, verificando que los datos
   siguen.
7. Si algo falla, restaurar el archivo y reiniciar.

Afecta a todos los proyectos de la máquina, por eso no se hace desde este.
