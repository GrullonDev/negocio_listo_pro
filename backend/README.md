# Backend — NegocioListo Pro

Backend REST API construido con [Dart Frog](https://dartfrog.vgv.dev/) y PostgreSQL.

## Estructura

```
backend/
├── lib/src/
│   ├── config/        # Variables de entorno
│   ├── database/      # Pool de conexiones PostgreSQL
│   ├── common/        # Helpers JSON y validación
│   ├── auth/          # JWT, bcrypt, servicio de autenticación
│   ├── platform/      # Administración de la plataforma
│   ├── transactions/  # Servicio de transacciones financieras
│   ├── bookings/      # Servicio de citas
│   ├── customers/     # Servicio de clientes y puntos
│   └── coupons/       # Servicio de cupones y canjes
├── routes/
│   ├── _middleware.dart          # CORS, logging, providers
│   ├── health.dart               # GET /health
│   └── api/v1/
│       ├── _middleware.dart      # Auth JWT middleware
│       ├── auth/                 # register-business, login, me, logout
│       ├── transactions.dart     # GET/POST /api/v1/transactions
│       ├── dashboard/summary.dart
│       ├── bookings/             # GET/POST + PATCH /:id
│       ├── customers/            # GET/POST + GET /:id + POST /:id/points
│       └── coupons/              # GET/POST + POST /redeem
├── migrations/                   # SQL versionadas
├── .env.example
└── pubspec.yaml
```

## Endpoints

| Método | Ruta | Auth | Descripción |
|--------|------|------|-------------|
| GET | /health | No | Health check |
| POST | /api/v1/auth/register-business | No | Registrar negocio + owner |
| POST | /api/v1/auth/login | No | Login → JWT |
| GET | /api/v1/auth/me | Sí | Sesión actual |
| POST | /api/v1/auth/logout | Sí | Cerrar sesión |
| GET | /api/v1/dashboard/summary | Sí | Métricas financieras |
| GET/POST | /api/v1/transactions | Sí | Listar/crear transacciones |
| GET/POST | /api/v1/bookings | Sí | Listar/crear citas |
| PATCH | /api/v1/bookings/:id | Sí | Actualizar estado de cita |
| GET/POST | /api/v1/customers | Sí | Listar/crear clientes |
| GET | /api/v1/customers/:id | Sí | Detalle de cliente |
| POST | /api/v1/customers/:id/points | Sí | Agregar puntos |
| GET/POST | /api/v1/coupons | Sí | Listar/crear cupones |
| POST | /api/v1/coupons/redeem | Sí | Canjear cupón |
| GET | /api/v1/sync/changes | Sí | Pull sync con cursor (entity_type, since, limit) |

## Arranque local

Ver [docs/DEVELOPMENT_SETUP.md](../docs/DEVELOPMENT_SETUP.md). El servidor
escucha solo en loopback; un despliegue en contenedor necesita
`BACKEND_HOST=0.0.0.0`.

## Secreto JWT

`JWT_SECRET` firma las sesiones de negocio y de plataforma. Es obligatorio y no
tiene valor de reserva. Si falta, está vacío, tiene menos de 32 bytes, conserva
un valor de ejemplo o es repetitivo, el servidor termina con código 78 sin
abrir el puerto. El mensaje indica el motivo, nunca el valor.

- Generar uno por entorno: `openssl rand -hex 32`.
- Una variable del entorno tiene prioridad sobre `backend/.env`, también si está
  vacía: en ese caso el arranque se rechaza en lugar de usar `.env`.
- No lo comparta entre entornos ni lo escriba en el repositorio, en registros o
  en capturas. En un despliegue, use el gestor de secretos de la plataforma.
- Estas reglas detectan descuidos, no miden aleatoriedad: use siempre un valor
  generado. Si contiene un texto típico de ejemplo (`changeme`, `jwt-secret`…)
  se rechaza aunque el resto sea aleatorio: no le añada prefijos.
- `tool/migrate.dart` no firma sesiones y no lo necesita.

### Rotación

Rote si el valor pudo verse, si alguien con acceso deja el equipo o si alguna
instalación arrancó sin `JWT_SECRET` propio (usó un valor público).

1. Genere el nuevo secreto y guárdelo donde lo lea el servidor.
2. Reinicie **todas** las instancias a la vez: solo se lee al arrancar y las que
   conserven el anterior rechazarán los tokens nuevos.
3. Compruebe que un token anterior recibe 401 y que se puede iniciar sesión.
4. Elimine el secreto anterior.

Rotar invalida de inmediato todas las sesiones, de negocio y de plataforma: los
usuarios deben volver a entrar. No cambia contraseñas ni datos. No hay periodo
de convivencia entre dos secretos.

## Base de datos y migraciones

`tool/migrate.dart`, `tool/platform_admin.dart` y `tool/check_database.dart`
exigen `DATABASE_HOST`, `DATABASE_PORT` y `DATABASE_NAME` en `backend/.env` o en
el entorno; si faltan o el puerto no es un número, terminan con código 78 sin
conectar. Muestran el destino sin usuario ni contraseña.

- `dart run tool/check_database.dart`: conexión, versión, esquema y estado de
  cada migración. Solo lectura. Avisa si los datos parecen estar en otro
  esquema, con la misma regla que `migrate.dart`.
- `dart run tool/migrate.dart`: muestra la base, el equipo y el puerto y aplica
  lo pendiente. Antes de registrar un archivo comprueba tablas, columnas,
  restricciones e índices. Si no coinciden, lista las diferencias, termina con
  código 1 y ese archivo no cambia ni registra nada; los anteriores se conservan.
  Sin nada pendiente también comprueba lo registrado. Ante un error de
  PostgreSQL indica el archivo y el código SQLSTATE, sin el texto del servidor.
- Si el primer esquema de `search_path` no tiene `tenants` y `users` pero otro
  sí, o las tiene sin ningún negocio y otro sí los tiene (entre los que el
  usuario puede leer), se detiene sin cambiar nada: corrija el `search_path`
  antes de repetir.

Para comprobarlo crea un esquema temporal que siempre revierte: el usuario
necesita permiso `CREATE` en la base. En las tablas de la app solo admite
añadidos a mano de estos tipos: columnas que no sean de un dominio ni generadas y
que admitan `NULL` o tengan valor por defecto o identidad, índices no únicos
sobre columnas (sin expresiones ni condición) y disparadores desactivados.
Rechaza además tablas `UNLOGGED` o particionadas, herencia, seguridad por filas,
reglas y claves foráneas desactivadas.

No detecta un valor por defecto que falle al ejecutarse ni tablas propias con
claves foráneas hacia las de la app (pueden impedir borrados). **No revisa**
permisos (`GRANT`), propietarios, publicaciones, el cuerpo de las funciones ni
los datos. De la base real muestra nombres, tipos y columnas, no expresiones.
Ante una diferencia, haga una copia, corrija el esquema a mano y repita.

El volumen de PostgreSQL se explica en
[docs/DEVELOPMENT_SETUP.md](../docs/DEVELOPMENT_SETUP.md#volumen-de-postgresql).

## Volver a una versión anterior

Haga siempre una copia de la base antes.

- El esquema no necesita revertirse.
- Antes de arrancar un backend anterior, defina `BOOTSTRAP_SUPER_ADMIN=false`:
  las versiones anteriores crean un administrador por sí solas.
- Una versión anterior de la app añade datos de ejemplo si el negocio no tiene
  ningún dato. Los existentes se conservan.
- Un `compose.yaml` anterior puede usar otro volumen: lo escrito entretanto no se
  ve allí, pero no se pierde.

## Administrador de plataforma

Al arrancar, el servidor no crea, reactiva ni modifica administradores, y funciona
aunque no haya ninguno. Quien opera el servidor los gestiona a mano, desde `backend/`, con
la misma configuración de base de datos que las migraciones:

```
dart run tool/platform_admin.dart create --name "Nombre" --email persona@empresa.com
dart run tool/platform_admin.dart reset-password --email persona@empresa.com
dart run tool/platform_admin.dart reset-password --id <id de platform_users>
```

- La contraseña se pide por teclado sin mostrarla. No se admite como argumento ni
  se lee de `.env`. Si la entrada no es una terminal, se toma de su primera línea.
- Requisitos: de 12 caracteres a 72 bytes, sin textos de ejemplo o muy comunes,
  sin el usuario del correo y sin repeticiones. Use un gestor de contraseñas.
- `create` solo sirve para la primera cuenta: se niega si ya existe alguna, aunque
  esté desactivada. Dos altas simultáneas crean una sola.
- El correo de la cuenta nueva debe tener un formato estándar, sin caracteres
  acentuados.
- `reset-password` cambia la contraseña, retira la marca `must_change_password` y
  actualiza `updated_at`; no toca el correo ni el estado: una cuenta desactivada
  sigue desactivada. Use `--id` si el correo guardado está vacío, tiene espacios
  alrededor o se repite; después hay que corregirlo (ver la recuperación).
- Ambas quedan en `platform_audit_logs`, sin la contraseña.
  La cuenta afectada figura también como autora: anote aparte quién la ejecutó.
- Si interrumpe la petición de contraseña con `Ctrl+C` y la terminal deja de
  mostrar lo que escribe, ejecute `stty echo` (macOS y Linux).
- Código de salida: 0 si se hizo, 1 si se rechazó, 64 si faltan argumentos.

`BOOTSTRAP_SUPER_ADMIN` y `SUPER_ADMIN_*` ya no se usan. Si siguen definidas, el
servidor avisa con sus nombres: bórrelas, porque contienen una contraseña.

### Rotar la contraseña

Con la sesión iniciada, `PATCH /api/v1/platform/me/password` con
`current_password` y `new_password` (mismos requisitos). Si no se conoce la
actual, use `reset-password`.

### Recuperar una instalación existente

Las contraseñas que este proyecto publicó como valor por defecto o de ejemplo se
consideran divulgadas. El servidor rechaza el acceso con ellas como si fueran
incorrectas y lo anota en su registro, pero **no cambia la cuenta**. Tampoco
permite cambiarlas con una sesión ya abierta. Siga este procedimiento; hágalo
también si no sabe qué contraseña tiene la cuenta, si se generó sola en el primer
arranque (quedó en el registro) o si pudo verse:

1. Obtenga la autorización de quien responde por la instalación y haga una copia
   de la base.
2. Localice las cuentas:
   `SELECT id, email, is_active, created_at FROM platform_users;`
3. Ejecute `reset-password` para cada cuenta activa que deba seguir. Si su correo
   está vacío, tiene espacios alrededor o se repite sin contar mayúsculas, la
   pantalla de acceso no puede usarlo. Con la misma autorización, asígnele uno
   válido y sin usar:

   ```sql
   UPDATE platform_users
   SET email = lower(btrim('nuevo@empresa.com')), updated_at = now()
   WHERE id = '<id>' AND NOT EXISTS (
     SELECT 1 FROM platform_users
     WHERE lower(btrim(email)) = lower(btrim('nuevo@empresa.com'))
       AND id <> '<id>');
   ```

   Debe responder `UPDATE 1`; con `UPDATE 0` no cambió nada: revise el id y elija
   otro correo. Compruebe que cada cuenta activa recuperada puede entrar.
4. Desactive las que no reconozca, sin borrarlas:
   `UPDATE platform_users SET is_active = false, updated_at = now() WHERE id = '…';`
5. Rote `JWT_SECRET` y reinicie (ver arriba); si puede, ya al actualizar. Hasta
   que caduque (`JWT_ACCESS_EXPIRY_MINUTES`), un token anterior sigue valiendo y
   permite cambiar la contraseña de la cuenta a quien la conozca, salvo que sea
   una de las publicadas.
6. Revise `platform_audit_logs`, los negocios y sus usuarios por si hubo accesos
   ajenos. Cambiar la contraseña no deshace lo que alguien hiciera antes.
7. Borre las variables retiradas de `.env` y los registros con contraseñas.

Si solo queda una cuenta desactivada, reactivarla es una decisión explícita, y
siempre **después** de cambiar su contraseña: al revés, la anterior volvería a
servir entretanto. Ejecute `reset-password` y, solo si termina con código 0:
`UPDATE platform_users SET is_active = true, updated_at = now() WHERE id = '…';`
Corrija antes su correo si hace falta (paso 3) y compruebe que puede entrar.
Los tokens anteriores que no hayan caducado también volverían a servir: rote antes
`JWT_SECRET` (paso 5).

## Pruebas de integración

Con PostgreSQL en marcha, desde `backend/`: `dart test`.

**El backend no pasa todas las pruebas.** Estas 10 están omitidas porque
describen defectos confirmados; `dart test --run-skipped` las ejecuta y fallan:

| Prueba | Comportamiento actual | Tarea |
|---|---|---|
| Cita con cliente de otro negocio (base de datos) | Se guarda | NLP-004 |
| Cita con cliente de otro negocio (API) | 201 | NLP-004 |
| Canje con cliente de otro negocio | 200 | NLP-004 |
| Clave de canje reutilizada por otro negocio | 200, revela el cupón ajeno | NLP-004 |
| Clave de movimiento repetida entre negocios | 201, el dato se pierde | NLP-004 |
| Negocio suspendido inicia sesión | 200 | NLP-005 |
| Correo ya registrado | 201 | NLP-005 |
| Monto negativo | 201 | NLP-009 |
| Tipo de movimiento inválido | 500 | NLP-010 |
| Descarga de sincronización | 500 | NLP-006 |
