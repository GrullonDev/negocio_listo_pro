# NLP-004 — Aislamiento de datos por negocio

Estado: **arquitectura aprobada (una base Isar por negocio); D1–D4 decididas; sin implementar** · Autor: Claude Code (autorrevisión) · 2026-12-29

Etiquetas: **[E]** comprobado ejecutando · **[C]** verificado leyendo el código · **[P]** propuesta.

> Describe fallos sin corregir y el repositorio es público. No publicarlo sin decidirlo antes; hacer privado el repositorio no retira lo ya publicado.

## 1. Decisiones

Aprobadas por Jorge el 2026-12-29. Las alternativas se conservan como contexto.

| | Decisión |
|---|---|
| D1 | No se sabe: tratar todos los datos existentes como valiosos |
| D2 | b) Importación guiada y autorizada; se puede posponer, con respaldo, recuperación, verificación y asignación explícita |
| D3 | a) Correo único en toda la plataforma, normalizado; detectar conflictos sin modificarlos; no cerrar la puerta a un usuario con varios negocios |
| D4 | Excluir credenciales, sesión, tokens, bases de negocio y sincronización de la copia automática de Android. Respaldo y recuperación seguros van en una tarea aparte |

No se publica para negocios reales sin un mecanismo de recuperación verificado.

### D1. ¿Hay algún dispositivo con datos reales de un negocio?

| Alternativa | Efecto en el plan |
|---|---|
| Sí | 004B se ensaya primero con una copia de esos datos; tamaño M → L |
| No, confirmado | 004B se construye igual, con datos de prueba |
| No se sabe | Se trata como “sí” |

**Recomendación:** tratarlo como “sí” hasta revisar cada dispositivo. **Riesgo:** un “no” equivocado puede dejar datos fuera de la vista o sin copia.

### D2. ¿Quién puede importar los datos anteriores sin dueño?

| Alternativa | Riesgo |
|---|---|
| a) La cuenta que inicia sesión, confirmando y volviendo a escribir su contraseña | Las únicas cuentas actuales son las sembradas, con claves divulgadas: quien tenga el equipo podría quedarse con los datos |
| b) Solo una persona autorizada, en una sesión guiada (usted elige el negocio) | Requiere intervención por dispositivo |
| c) Nadie: solo exportar y consultar | No se pierde nada, pero hay que volver a capturar |

**Recomendación:** b) si hay pocos dispositivos; a) si son muchos y no controlados, ofreciendo siempre “dejar para después”. **Efecto:** b) necesita menos interfaz; a) añade pantallas y pruebas de reclamo único; c) reduce 004B a S/M.

### D3. ¿Cómo se identifica al usuario al iniciar sesión?

Hoy el correo es único solo dentro de cada negocio y el login toma el primero que coincide [C][E].

| Alternativa | Riesgo / coste |
|---|---|
| a) Correo único en toda la plataforma | Una persona con dos negocios necesita dos correos; la migración falla si ya hay duplicados (en la base de desarrollo hay 0 [E]) |
| b) Pedir además un identificador de negocio | Un campo más y errores del usuario |
| c) Un usuario con varios negocios y selector | El más flexible; cambia esquema, tokens y app (L) |

**Recomendación:** a) ahora; c) más adelante si el producto lo pide. **Efecto:** a) añade un índice único sobre `lower(email)` a la migración 006 y responde 409 al registrar un correo repetido.

### D4. ¿Se permite la copia de seguridad automática de Android sobre estos datos?

Hoy está permitida por defecto [C].

| Alternativa | Riesgo |
|---|---|
| a) Mantenerla | Datos de clientes y hashes débiles de contraseña pueden ir a la nube de Google del usuario |
| b) Desactivarla | Como la sincronización no funciona, perder el teléfono es perder los datos |
| c) Excluir solo credenciales y sesión | Al restaurar hay que volver a crear el acceso |

**Recomendación:** a) sin cambios hasta que existan sincronización o exportación; revisar en NLP-005. No es un respaldo fiable (cuota de 25 MB por app, y no está probado aquí). **Efecto:** ninguno en a); un cambio pequeño de manifiesto en b) o c).

## 2. Arquitectura final [P]

### App
- **Base del dispositivo** (la actual `default`): credenciales, sesión y diario de migración. Sus colecciones de negocio quedan en cuarentena.
- **Base por negocio** `t_<sha del tenantId>`: movimientos, citas, clientes, cupones, cola, cursores y `TenantOwner`. Si el dueño no coincide, no se abre.
- **`TenantSession`** (scope de GetIt): abre la base y crea datasources, repositorios, sincronización y BLoC con el `tenantId` fijo. No lee `SessionContext` en cada operación.
- **Estados:** `sin sesión → abriendo → listo → cerrando`. Solo en `listo` se muestran datos. Si falla la apertura, pantalla de error; nunca otra base.
- **Cambio y cierre:** dejar de aceptar operaciones, detener el temporizador, esperar las operaciones en curso, cerrar rutas y diálogos, cerrar BLoC, descartar el scope, cerrar la base, borrar tokens. Las referencias antiguas fallan porque su base está cerrada.
- **Reinicio:** restaura la sesión guardada y repite la apertura.
- El comportamiento de Isar al cerrar con operaciones en curso se confirma con una prueba antes de construir sobre él.

### Backend
- El negocio sale solo del token verificado. Esto **depende de NLP-015**: con el secreto de reserva se puede falsificar el token.
- Claves foráneas compuestas `(id, tenant_id)`: la base rechaza referencias cruzadas aunque haya concurrencia.
- Tabla `idempotency_keys (tenant_id, key, operation, request_hash, resource_id)`. Clave e inserción van en la misma transacción: misma clave y mismo contenido devuelve el resultado original; contenido distinto responde **409**; dos peticiones simultáneas producen un solo registro. El `id` del movimiento lo genera el servidor.
- Se aplica a todas las escrituras donde la app ya envía clave: movimientos, citas, clientes, puntos, cupones y canjes.
- Un id ajeno responde como uno inexistente (404).
- **Sincronización:** `sync/changes` sigue sin funcionar (B04). No se habilita aquí; en NLP-006 deberá usar el negocio del token. No se activan el login remoto ni la sincronización.

## 3. Orden y dependencias

| Paso | Contenido | Depende de | Tamaño |
|---|---|---|---|
| 0 | NLP-015 (secreto JWT) y NLP-018 (`DEMO_RESET`) | — | S |
| 1 | **004C** backend | 002, 015, D3 | M |
| 2 | **004A** base por negocio | 001; D4 | L |
| 3 | **004B** datos anteriores | 004A, D1, D2 | M (L con datos reales) |

- 004A y 004B se publican **juntas**; sin 004B los datos anteriores dejarían de verse.
- Nada se publica a medias: una versión con aislamiento exige 004A, 004B y 004C completos.
- Publicar además exige NLP-014 a 018. NLP-016 deja la app sin forma de entrar hasta NLP-003, así que **no hay release posible antes de NLP-003**.
- R07, R13 y R14 quedan en NLP-004.

## 4. Migración de PostgreSQL (004C)

1. **Respaldo:** `pg_dump` fuera del repositorio y prueba de restauración en una base nueva.
2. **Comprobación previa** (dentro de la propia migración): referencias cruzadas en citas, puntos, canjes y tokens; correos duplicados si D3 = a. Si hay alguna, aborta sin cambiar nada. No borra ni corrige.
3. **`006_tenant_isolation.sql`**, sin editar 001–005: `UNIQUE (id, tenant_id)` en clientes, cupones y usuarios; claves foráneas compuestas; idempotencia de canjes por negocio; tabla `idempotency_keys`; índice de correo si D3 = a. Debe poder ejecutarse dos veces sin error.
4. **Verificación:** conteos por tabla antes y después, restricciones presentes y `VALIDATE` implícito correcto.
5. **Recuperación:** si falla, la transacción se revierte. Después de aplicada, se corrige con una migración nueva; nunca se restaura encima de la base existente (se restaura en otra y se apunta `.env` a ella).

Las claves de movimientos anteriores (cuando la clave era el `id`) se reconocen dentro del mismo negocio para no duplicar al reintentar.

**Ensayo [E]:** un borrador de las restricciones se ejecutó sobre una base desechable: con una fila cruzada abortó y la conservó; con datos limpios se aplicó; después rechazó una cita cruzada. La base de desarrollo tiene 0 referencias cruzadas y 0 correos repetidos.

## 5. Migración local (004B)

Principio: los datos actuales no tienen dueño demostrable.

1. **Inspección:** contar por colección, separar registros demo (`demo-*`) y comprobar espacio libre.
2. **Respaldo:** `copyToFile`; abrir la copia y comparar conteos. Sin copia verificada no se continúa.
3. **Cuarentena:** la base original no se modifica ni se borra; la app no muestra sus datos de negocio.
4. **Decisión explícita** (D2): importar en un negocio concreto, o dejar para después. Nunca automático.
5. **Copia idempotente** por identificador estable. Si ya existe con contenido distinto, o hay un código de cupón repetido, se informa y **no se sobrescribe**.
6. **Verificación:** conteos, identificadores únicos, sumas de importes y puntos, y dueño de la base. Los modelos locales no tienen referencias entre colecciones.
7. **Diario:** `inspeccionado → respaldado → copiando → verificado → completado`. Una interrupción se reanuda; no se marca completo sin verificar.
8. **Recuperación:** descartar solo lo copiado en esa importación y repetir. Originales y copia se conservan hasta autorización.

Una versión anterior de la app lee la base original, pero no verá lo creado después.

## 6. Criterios de seguridad

1. B no lista, lee, cuenta ni modifica nada de A, en la app ni en la API.
2. No se muestra ningún dato antes de abrir la base correcta.
3. Tras cerrar sesión no quedan pantallas, BLoC, consultas ni temporizadores del negocio anterior.
4. Una referencia anterior a la base de A no puede leer ni escribir.
5. La cola y los cursores de A solo se procesan con la sesión de A.
6. El backend obtiene el negocio solo de un token firmado con un secreto obligatorio.
7. La base rechaza cualquier referencia entre negocios.
8. Las claves de idempotencia no se comparten ni revelan datos entre negocios; contenido distinto da 409.
9. Ningún registro anterior se asigna, borra o sobrescribe sin confirmación.
10. Una migración fallida o interrumpida no pierde datos.
11. Análisis sin hallazgos y ninguna prueba de aislamiento omitida.

## 7. Pruebas de regresión

Todas usan bases desechables.

| Área | Pruebas | Parte |
|---|---|---|
| Citas y canjes con cliente ajeno (base y API) | Activar las 3 omitidas | 004C |
| Claves repetidas entre negocios (canje y movimiento) | Activar las 2 omitidas | 004C |
| Acceso cruzado a clientes, citas, puntos y cupones | Ya activas; se mantienen | 004C |
| Misma clave: repetida, contenido distinto, simultánea | Nuevas | 004C |
| Canjes simultáneos no superan el máximo | Nueva | 004C |
| Migración 006: aborta con datos cruzados, conserva filas, repetible | Nuevas | 004C |
| Registros, puntos, códigos de cupón y cola separados | Activar las 4 omitidas | 004A |
| Cambio de sesión, cierre, reinicio, referencias antiguas | Nuevas | 004A |
| Operación en curso durante un cambio de sesión | Nueva | 004A |
| Cursores y sincronización fallida por negocio | Nuevas | 004A |
| Respaldo, cuarentena, importación, interrupción en cada paso, repetición, conflictos | Nuevas | 004B |

Las pruebas omitidas de otras tareas siguen omitidas. Ninguna se elimina ni se debilita; las de app conservan sus aserciones aunque cambie cómo se construyen los repositorios.

## 8. Archivos previstos [P]

**004C** (`backend/`)
- Nuevos: `migrations/006_tenant_isolation.sql`, `lib/src/common/idempotency.dart`.
- Cambian: `lib/src/{bookings,coupons,customers,transactions}/*_service.dart`; `lib/src/auth/auth_service.dart` (según D3); las rutas de escritura de `routes/api/v1/`; `test/integration/{api_test,database_test}.dart` (incluida la lista de migraciones esperadas); `README.md`.

**004A** (`lib/`, `test/`)
- Nuevos: `core/tenancy/{tenant_database,tenant_session,tenant_owner_model}.dart` (y su `.g.dart`), pruebas en `test/core/tenancy/`.
- Cambian: `core/di/injection_container.dart`, `app/app.dart`, `core/session/session_context.dart`, los 4 `*_repository_impl.dart`, `core/sync/{sync_repository,sync_service,pull_sync_service}.dart`, `core/sync/presentation/sync_bloc.dart`, `features/auth/presentation/pages/home_page.dart`, `core/demo/demo_seeder.dart`, `test/features/tenant_isolation/`.

**004B**
- Nuevos: `core/migration/{legacy_inspector,legacy_backup,legacy_importer,migration_journal}.dart` (y su `.g.dart`), pantalla en `features/legacy_data/`, sus pruebas.
- Cambian: `core/di/injection_container.dart`, `app/app.dart`.

## 9. Ramas sugeridas (las crea Jorge)

- `feature/nlp-004c-backend-tenant-isolation`, desde el HEAD actual, que ya contiene NLP-001 y NLP-002.
- `feature/nlp-004ab-tenant-database`, después de integrar 004C.
