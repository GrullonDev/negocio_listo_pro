# NegocioListo Pro — Evaluación técnica y backlog

Actualizado: 2026-12-29 · Rama: `feature/nlp-001-baseline` · Tipo de revisión: autorrevisión (sin revisor independiente)

Etiquetas: **[E]** ejecutado y comprobado · **[C]** verificado leyendo el código, sin ejecutar · **[S]** supuesto · **[P]** propuesta.

Este documento se versiona con el código. Los hallazgos de seguridad se describen sin credenciales ni pasos de explotación; el detalle se comparte por un canal privado.

## 1. Línea base antes de NLP-001: FAIL

Estado histórico, previo a la estabilización (resultado actual en la sección 9).

| Comprobación | Resultado |
|---|---|
| Análisis de `lib` y `test` | FAIL: 2 errores en código Isar generado [E] |
| `flutter test` | FAIL: 15 pasan; una prueba de sincronización no compila [E] |
| Backend: pruebas | No existían |
| `flutter analyze` desde la raíz | 620 hallazgos, en buena parte porque `backend/` no estaba excluido [E] |
| Migraciones, API, autenticación, aislamiento, sincronización | BLOCKED: no había PostgreSQL |

## 2. Errores críticos (ya existían antes de la actualización de herramientas)

### La app y la nube no están conectadas
- **B01 [C]** El inicio de sesión es solo local: nada se encola y los negocios creados en el panel global no pueden entrar a la app.
- **B02 [C]** `SyncBloc` se crea de forma perezosa y nadie lo lee: la sincronización periódica no arranca.
- **B03 [C]** El manifiesto principal de Android no declara `INTERNET`; en release fallará toda la red.

### La sincronización fallaría al activarse
- **B04 [E]** La descarga de cambios (`sync/changes`) responde error 500.
- **B05 [C]** Citas: el cliente envía `date`; el servidor exige `start_at`.
- **B06 [C]** Puntos: el cliente no envía `reason`, obligatorio en el servidor.
- **B07 [C]** Cupones de monto fijo: el nombre del tipo difiere entre app y base.
- **B08 [C]** El servidor genera identificadores nuevos: habrá duplicados y actualizaciones perdidas.
- **B09 [C]** Clientes y cupones ignoran la clave de idempotencia.
- **B10 [C]** El cambio local y su operación en cola se escriben en transacciones separadas.
- **B11 [C]** La cola no está separada por negocio.
- **B12 [C]** No hay renovación de sesión; las operaciones fallidas quedan sin aviso.
- **B13 [C]** `SyncBloc.close()` cierra un stream de un servicio compartido.

### Panel global y API
- **B14 [C]** Las actualizaciones de negocios, marcas y usuarios pasan parámetros que el SQL no usa.
- **B15 [C]** La auditoría guarda metadatos que no son JSON válido.
- **B16 [C]** La contraseña temporal de un negocio nuevo no se muestra ni se puede cambiar desde la app.
- **B23 [E]** Un tipo de movimiento inválido responde 500 en lugar de 400.

### Datos y pantallas
- **B17 [C]** “Órdenes Registradas” cuenta todas las transacciones, gastos incluidos.
- **B18 [C]** Los formularios de montos muestran `$` en lugar de `Q`.
- **B19 [C]** Un cupón con fecha elegida vence al comenzar ese día.
- **B20 [C]** El canje no se vincula a cliente, venta ni historial.
- **B21 [C]** Clientes ordenados de Z a A.
- **B22 [C]** Datos demo de estilo dominicano y moneda `DOP` por defecto en el backend.

## 3. Riesgos de seguridad e integridad (preexistentes)

| ID | Riesgo | Base |
|---|---|---|
| R01 | Los datos locales no están separados por negocio | [C] |
| R02 | Las compilaciones incluyen cuentas y datos de demostración | [C] |
| R03 | Hay valores por defecto para el administrador de plataforma y para secretos | [C] |
| R04 | El estado del negocio no se aplica al iniciar sesión | [E] |
| R05 | La unicidad del correo no es coherente con el inicio de sesión | [E] |
| R06 | Los roles no se aplican en la API | [C] |
| R07 | Las relaciones entre registros no verifican que sean del mismo negocio | [E] |
| R08 | El hash local de contraseñas es débil | [C] |
| R09 | La API necesita endurecimiento (límites, CORS, TLS, revocación) | [C] |
| R10 | El dinero se maneja como `double` | [C] |
| R11 | El servidor no valida montos ni puntos negativos | [E] |
| R12 | La firma de release está pendiente | [C] |
| R13 | La clave de idempotencia de canjes no se filtra por negocio | [E] |
| R14 | La clave de idempotencia de movimientos colisiona entre negocios y descarta datos | [E] |

## 4. Rendimiento

No hay mediciones todavía. Posibles cuellos de botella [C]:
- El dashboard carga todas las transacciones para mostrar 10 y sumar totales.
- Ninguna lista pagina; no hay índices Isar por fecha, negocio o estado de cola.
- Cada recarga emite `Loading` y sustituye la pantalla por un indicador.
- Isar, sembrado y dependencias se esperan antes de `runApp`.
- `SyncService` espera el retroceso exponencial dentro del ciclo y bloquea la cola.

[P] Medir en modo profile, con 10 000 transacciones, antes de optimizar.

## 5. Arquitectura actual y reutilización

- Flutter por funcionalidades (`data` / `domain` / `presentation`), BLoC, GetIt, `dartz`, Isar.
- Backend Dart Frog con SQL directo en servicios; JWT separado para negocio y plataforma; 5 migraciones con registro de versiones (`tool/migrate.dart`).
- **Discrepancia:** `.AGENTS/agents.md` dice que no hay backend ni cliente HTTP. `BACKEND_MIGRATION_PLAN.md` describe un estado anterior (planeaba Argon2id y montos en centavos).

Reutilizable: `AppTheme` y tokens, `ResponsiveCenter`, `BrandConfig.formatMoney`, `ScanCouponPage`, `SyncRepository`/`SyncService`, `ApiClient`, casos de uso y BLoCs, middleware y esquema multi-negocio, marcas nativas.

## 6. Funcionalidad

| Área | Existe | Falta |
|---|---|---|
| Finanzas | Ingresos, gastos, balance, últimos 10 | Filtros, métodos de pago, caja, pendientes, reportes |
| Citas | Alta, lista por día, estados básicos | Duración, traslapes, empleados, horarios, reprogramar, cobro |
| Clientes | Alta, puntos manuales, niveles | Historial, canje de puntos, reglas, QR |
| Cupones | Crear, canjear, escanear QR | Generar y compartir QR, restricciones, historial |
| Plataforma | Negocios, marcas, auditoría (con fallos) | Planes, pruebas gratis, permisos |
| Catálogo, POS, pedidos, inventario, empleados, portal | No existen | Todo |

## 7. Backlog priorizado [P]

Complejidad: S, M, L, XL. Salvo que se indique otra cosa, las tareas están **pendientes y sin QA**.

### Sprint 1 — Estabilización

| ID | Historia | Requisitos técnicos | Criterios de aceptación | Dep. | Pri | C |
|---|---|---|---|---|---|---|
| NLP-001 ✅ | Como desarrollador, quiero que el proyecto compile | Isar, `material_ui`, análisis separado | Completado (§9) | — | P0 | S |
| NLP-002 | Como equipo, quiero probar el backend | PostgreSQL local, migrador, pruebas de API | Implementado, pendiente de revisión (§10) | — | P0 | M |
| NLP-003 | Como dueño, quiero entrar con mi cuenta real | Login remoto, sesión offline, refresh, `INTERNET` (B01, B03, B12, B16) | Un negocio creado en el panel entra, también sin red después | 002 | P0 | L |
| NLP-004 | Como negocio, quiero que mis datos sean solo míos | Una base Isar por negocio y restricciones en el backend (R01, R07, R13, R14, B11); ver `NLP-004_PROPUESTA.md` | Dos negocios no se mezclan | 001, 002 | P0 | L |
| NLP-005 | Como sistema, quiero acceso seguro | Sin valores por defecto ni demo en release, hash fuerte, suspensión, correo, roles, relaciones por negocio (R02–R09) | Pruebas de acceso denegado pasan | 003 | P0 | L |
| NLP-006 | Como dueño, quiero sincronizar sin duplicados | IDs del cliente, idempotencia, contratos, cola atómica (B02, B04–B10, B13) | Crear sin red y reconectar deja un solo registro | 002–004 | P0 | XL |
| NLP-007 | Como dueño, quiero ver el estado de sincronización | Indicador y reintento | Ningún fallo queda oculto | 006 | P1 | M |
| NLP-008 | Como administrador, quiero editar negocios y marcas | B14, B15 | Editar y auditar sin errores | 002 | P1 | S |
| NLP-009 | Como dueño, quiero montos exactos en quetzales | Centavos, `Q`, datos demo GT (R10, R11, B18, B22) | Sumas exactas; sin `$` ni `DOP` | 002, 004 | P0 | L |
| NLP-010 | Como cajero, quiero cifras y cupones correctos | B17, B19, B21, B23 | Pruebas de cada caso | 001 | P1 | S |
| NLP-011 | Como equipo, quiero documentación fiel | AGENTS.md, README, guion | Sin contradicciones con el código | 006 | P2 | S |
| NLP-012 | Como usuario, quiero leer y tocar todo en pantallas angostas | Altura visible de botones de cupones, `Expanded` en lealtad, tokens de espaciado, montos juntos, textos truncados, decidir el límite de 130 % | Sin desbordes ni texto esencial cortado a 320 y 360 dp, con pruebas | 001 | P1 | M |
| NLP-013 | Como equipo, quiero compilaciones reproducibles | Versionar `pubspec.lock` de app y backend; `--enforce-lockfile` en CI (§11) | Un clon nuevo resuelve las mismas versiones | Autorización | P1 | S |
| NLP-014 | Como operador, quiero un administrador sin credenciales por defecto | Sin valores en el código; alta explícita; cambiar la clave de cualquier instalación existente | El servidor no crea administradores; ninguna instalación usa la clave publicada. **Implementado, pendiente de integrar** (`qa/NLP-014.md`); falta aplicar la recuperación en las instalaciones existentes | 002 | P0 | S |
| NLP-015 | Como sistema, quiero que nadie pueda falsificar sesiones | Secreto JWT obligatorio y largo, sin valor de reserva; rotarlo donde se usó | Sin secreto válido el backend no arranca. **Implementado, pendiente de integrar** (`qa/NLP-015.md`); falta rotar donde se usó el valor público | 002 | P0 | S |
| NLP-016 | Como negocio, no quiero cuentas demo en mi app | Sin alta automática de cuentas; nunca en release | Una compilación release no tiene cuentas sembradas | 003 para publicar | P0 | S |
| NLP-017 | Como negocio, no quiero datos inventados | Datos demo desactivados por defecto, solo en negocio demo, nunca en release. **NLP-018 ya lo cubre en gran parte** (ver nota) | Una instalación limpia empieza sin movimientos, citas, clientes ni cupones; comprobado en un APK release | 018 | P0 | S |
| NLP-018 | Como negocio, no quiero perder datos por una opción de compilación | Quitar el borrado de `DEMO_RESET` o limitarlo a la base demo; nunca en release | Ninguna configuración borra datos de un negocio real. **Implementado, pendiente de integrar** (`qa/NLP-018.md`) | — | P0 | S |

**NLP-017 y NLP-018 se solapan.** Separar la base de demostración (018) obligó a desactivar el sembrado por defecto, que era el núcleo de 017. **[P]** Reducir NLP-017 a comprobarlo en un APK release y cerrarla; ya no depende de 004A. Quedan fuera los datos de ejemplo ya sembrados en bases de negocio (NLP-004B) y las cuentas demo, que se siguen creando en todas las compilaciones (NLP-016, abierta).

### Sprint 2 — Catálogo, POS y dashboard

| ID | Historia | Requisitos técnicos | Criterios de aceptación | Dep. | Pri | C |
|---|---|---|---|---|---|---|
| NLP-020 | Como dueño, quiero un catálogo | Productos, servicios, categorías, precio, costo, código, duración, activo; búsqueda; sync | CRUD offline y sincronizado | 006, 009 | P0 | L |
| NLP-021 | Como cajero, quiero vender rápido | Carrito, cliente opcional, descuento, efectivo/tarjeta/transferencia, operación atómica e idempotente | Venta local < 500 ms; doble toque no duplica | 020 | P0 | XL |
| NLP-022 | Como dueño, quiero historial, recibo y anulaciones | Permisos, reversos auditables | Anular revierte finanzas, puntos y cupón | 021 | P0 | L |
| NLP-023 | Como dueño, quiero abrir y cerrar caja | Apertura, cierre, diferencias | Cierre cuadra con ventas en efectivo | 021 | P1 | M |
| NLP-024 | Como dueño, quiero filtrar mis finanzas | Día, semana, mes, rango; flujo neto distinto de ganancia; consultas indexadas | Totales coinciden con datos; consulta < 200 ms | 021 | P1 | M |

### Sprint 3 — Citas y pedidos

| ID | Historia | Requisitos técnicos | Criterios de aceptación | Dep. | Pri | C |
|---|---|---|---|---|---|---|
| NLP-030 | Como negocio, quiero agenda sin traslapes | Horarios, duración, empleado, vista diaria/semanal, validación en servidor | No se guardan citas traslapadas | 020 | P1 | XL |
| NLP-031 | Como negocio, quiero gestionar y cobrar citas | Estados, reprogramar, no asistió, pago independiente, recordatorio | Cita completada pasa al POS | 021, 030 | P1 | L |
| NLP-032 | Como negocio, quiero gestionar pedidos | Flujo Pendiente→Entregado, pago independiente | Transiciones inválidas rechazadas | 020, 021 | P2 | L |

### Sprint 4 — Inventario, lealtad y cupones

| ID | Historia | Requisitos técnicos | Criterios de aceptación | Dep. | Pri | C |
|---|---|---|---|---|---|---|
| NLP-040 | Como dueño, quiero controlar existencias | Movimientos inmutables, mínimos, alertas, código de barras | Venta descuenta una vez; reembolso repone | 021 | P1 | L |
| NLP-041 | Como negocio, quiero puntos automáticos | Reglas configurables, libro de puntos, canje | Saldo = suma de movimientos | 021 | P1 | L |
| NLP-042 | Como cajero, quiero cupones en el cobro | QR, restricciones, historial; cupones limitados requieren servidor salvo reserva | Sin doble canje entre dispositivos | 021 | P1 | L |

### Sprint 5 — Portal y configuración

| ID | Historia | Requisitos técnicos | Criterios de aceptación | Dep. | Pri | C |
|---|---|---|---|---|---|---|
| NLP-050 | Como dueño, quiero adaptar la app a mi giro | Módulos por tipo, horarios, logo, empleados, permisos | Módulos no usados ocultos | 005 | P1 | L |
| NLP-051 | Como cliente, quiero reservar y pedir por web | Decidir tecnología antes; API pública con límites y validación | Sin conflictos ni datos ajenos | 030, 032 | P2 | XL |

### Sprint 6 — Plataforma y beta

| ID | Historia | Requisitos técnicos | Criterios de aceptación | Dep. | Pri | C |
|---|---|---|---|---|---|---|
| NLP-060 | Como operador, quiero planes y pruebas gratis | Derechos por función, sin cobro real | Plan vencido limita según regla | 008 | P2 | L |
| NLP-061 | Como operador, quiero salir a beta | TLS, respaldos, firma release, monitoreo, reportes PDF/Excel | Restauración probada | 005, 006 | P1 | L |

## 8. MVP comercial 1.0 [P]

**Incluye:** Sprint 1, catálogo, POS, anulaciones, caja, filtros de finanzas, agenda sin traslapes con cobro, puntos automáticos, cupones en el cobro, stock simple, configuración por giro, respaldos y firma release.

**Después:** pedidos, portal web, planes y suscripciones, Excel, inventario avanzado, promociones de cumpleaños, niveles configurables.

## 9. NLP-001 — completado

**Veredicto QA: PASS** (autorrevisión). Verificado de nuevo después de los commits: análisis sin hallazgos, 31/31 pruebas, APK de depuración compilado y un aviso informativo preexistente en el backend [E].

El primer commit de la serie (`fff456e`) no compila por sí solo: le faltan dos `.g.dart` de sincronización, incluidos en el siguiente. Conviene integrar la serie completa (por ejemplo, con *squash*).

### Regresiones de la actualización de herramientas

| Regresión | Estado |
|---|---|
| Código Isar sin regenerar (no compilaba) | Corregida |
| Migración a `material_ui` incompleta (7 archivos) | Corregida |
| Etiquetas de la navegación inferior partidas con texto grande | Corregida |
| “Movimientos recientes” desbordaba a 320 dp | Corregida |
| Botones “Verificar” y “Nueva Campaña”: la **altura visible** bajó de 48/44 dp a 20–26 dp. El **área táctil sigue siendo de 48 dp** | Abierta (NLP-012) |
| Se quitó un `Expanded` en lealtad; no se midió desborde | Abierta (NLP-012) |
| Tokens `AppSpacing` cambiados por números | Abierta (NLP-012) |

### Problemas que ya existían
- Etiquetas de tarjetas financieras, títulos y nombres truncados (también a 360 dp).
- Montos de la tarjeta de balance juntos (1 dp de separación), sin superponerse.
- Texto limitado al 130 %.

La medición se hizo a 320 y 360 dp. No se probó en teléfono físico, ni una compilación release, ni rendimiento.

## 10. NLP-002 — entorno de backend

### Entorno (Windows 11 Pro, 32 GB de RAM) [E]
- Docker no está instalado; **Podman 5.8** sí, con `postgres:16-alpine` ya descargada. No se instaló nada.
- PostgreSQL 16 en contenedor, solo en `127.0.0.1:5432`, con contraseña obligatoria.
- Guía paso a paso en `docs/DEVELOPMENT_SETUP.md`.
- La red puente de Podman falla en este equipo por un ajuste de la VM (`firewall_driver = "iptables"`, que netavark 2.0 no admite). Se usa `compose.podman-hostnet.yaml` sin modificar la VM.
- El disco `C:` estaba con 1.1 GB libres al empezar.

Frente a PostgreSQL 16 nativo, el contenedor no instala servicios en Windows, fija la versión y reutiliza `compose.yaml`. El nativo evitaría la VM, pero requiere instalación con permisos de administrador.

### Entregado
- Migrador (`backend/tool/migrate.dart`) con registro, suma de verificación, transacción por archivo y datos demo opcionales.
- Variables de entorno con prioridad sobre `.env`; secretos de desarrollo en `backend/.env`, no versionado.
- Servidor en loopback por defecto; reintento de inicialización si la base no estaba lista.
- Pruebas de integración con base desechable propia.
- Guía de arranque en `backend/README.md`.

### Resultados [E]
| Comprobación | Resultado |
|---|---|
| 5 migraciones desde cero y repetidas | PASS |
| Pruebas de integración | 32 pasan, **10 omitidas** por defectos conocidos (fallan si se ejecutan); no significa que todo el backend funcione |
| `dart analyze` | 1 aviso informativo preexistente |
| `/health` desde el equipo y desde el emulador (`http://10.0.2.2:8080`) | PASS |
| Peticiones desde la app (cliente Dart) | No probado |

Las pruebas omitidas cubren B04, B23, R04, R05, R07, R11, R13 y R14.

`dart_frog dev` necesita una terminal interactiva; las pruebas usan `dart_frog build`.

## 11. Reproducibilidad de dependencias

- La regla `pubspec.lock` de `.gitignore` no está anclada y excluye **los dos** archivos de bloqueo (app y backend). Se añadió a propósito (commit `fce12d9`) junto con carpetas generadas [C].
- Dart recomienda versionar el bloqueo en aplicaciones. Sin él, cada clon puede resolver versiones distintas.
- Ambos bloqueos actuales satisfacen sus `pubspec.yaml` (`pub get --enforce-lockfile`) [E].
- No hay CI en el repositorio.

**[P] NLP-013:** quitar la regla, versionar ambos archivos, usar `--enforce-lockfile` en CI y fijar Flutter 3.50.0 (`.fvmrc`). No se ha cambiado nada sin autorización.

## 12. Divulgación y corrección de hallazgos de seguridad

El repositorio es público y ya contiene, en su historial, valores por defecto y descripciones de vulnerabilidades. **Se consideran divulgados**: hacer privado el repositorio o reescribir el historial no retira las copias ya hechas. La corrección es cambiar el comportamiento y las credenciales.

| Hallazgo | Corrección | Tarea |
|---|---|---|
| Administrador de plataforma por defecto | Quitado del código, con alta manual (implementado, pendiente de integrar). En cada instalación existente falta seguir la recuperación de `backend/README.md`: quitar el valor del código no la corrige | NLP-014 |
| Secreto JWT de reserva (firma sesiones de negocio y de plataforma) | Exigirlo al arrancar (implementado, pendiente de integrar) y rotarlo | NLP-015 |
| Cuentas demo automáticas | No crearlas en release | NLP-016 |
| Datos demo automáticos | Desactivados por defecto (hecho en NLP-018, pendiente de integrar) | NLP-017 |
| `DEMO_RESET` borra datos de negocio | Limitado a la base demo (implementado, pendiente de integrar) | NLP-018 |

Regla para producción y release: nunca se activan en silencio credenciales demo, borrados ni secretos de reserva; ante una configuración ausente, el sistema falla con un mensaje claro.

No se sabe si existe alguna instalación desplegada con estos valores. Si la hay, rotar de inmediato.
