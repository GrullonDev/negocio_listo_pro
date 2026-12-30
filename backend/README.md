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
