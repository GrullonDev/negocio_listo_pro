# NegocioListo Pro — Evaluación técnica y backlog

Fecha: 2026-12-29 · Rama: `develop` (e98dba0 + 31 archivos preparados) · Tipo de revisión: autorrevisión (sin revisor independiente)

> Las secciones 1 a 6 describen la línea base **antes** de NLP-001. El resultado de la estabilización está en la sección 9.

Etiquetas: **[E]** ejecutado y comprobado · **[C]** verificado leyendo el código, sin ejecutar · **[S]** supuesto · **[P]** propuesta.

## 1. Veredicto de la línea base: FAIL

| Comprobación | Resultado |
|---|---|
| Árbol actual: análisis de `lib` y `test` | FAIL: 2 errores en código Isar generado [E] |
| Árbol actual: `flutter test` | FAIL: 15 pasan; `sync_repository_test.dart` no compila [E] |
| Copia con `build_runner` regenerado: análisis | 7 avisos informativos y 1 advertencia [E] |
| Copia regenerada: `flutter test` | PASS 22/22 [E] |
| Copia regenerada: APK de depuración | PASS, compila [E] |
| Backend: `dart analyze` (desde `backend/`) | 1 aviso informativo [E] |
| Backend: pruebas | No existen |
| `flutter analyze` desde la raíz | 620 hallazgos, en buena parte porque `backend/` no está excluido [E] |
| Migraciones, API, autenticación, aislamiento, sincronización | BLOCKED: no hay PostgreSQL |
| Ejecución en emulador, diseño adaptable, rendimiento | No ejecutado |

`test/widget_test.dart` solo comprueba `true`. Las pruebas se ejecutaron en una copia temporal para no alterar el árbol de trabajo.

## 2. Errores críticos

### La app y la nube no están conectadas
- **B01 [C]** El inicio de sesión es solo local (`auth_repository_impl.dart`). `AuthRemoteDataSource` no se usa, así que toda sesión es `local-*` y nada se encola. Los negocios creados en el panel global no pueden entrar a la app.
- **B02 [C]** `SyncBloc` se crea con un `BlocProvider` perezoso que nadie lee (`app.dart`): la sincronización periódica no arranca y la descarga (`SyncRequested`) nunca se dispara.
- **B03 [C]** El manifiesto principal de Android no declara `INTERNET`; en una compilación release fallará toda la red, incluido el panel global.

### La sincronización fallaría al activarse
- **B04 [C]** `sync/changes.dart` pide `context.read<String>()`, que nadie provee: toda descarga responde error.
- **B05 [C]** Citas: el cliente envía `date`; el servidor exige `start_at`.
- **B06 [C]** Puntos: el cliente no envía `reason`, obligatorio en el servidor.
- **B07 [C]** Cupones de monto fijo: se envía `fixedAmount`, la base exige `fixed_amount`; al descargar, `fixed_amount` se interpreta como porcentaje.
- **B08 [C]** El servidor genera IDs nuevos (en transacciones usa el ID de operación): habrá duplicados al descargar y las actualizaciones no encontrarán el registro.
- **B09 [C]** Clientes y cupones ignoran `idempotency_key`; un reintento duplica.
- **B10 [C]** El cambio local y su operación en cola se escriben en transacciones separadas.
- **B11 [C]** La cola no filtra por negocio: operaciones de A podrían enviarse con el token de B.
- **B12 [C]** No hay renovación de token (15 min). Tras 5 fallos la operación queda `terminal` sin avisar al usuario.
- **B13 [C]** `SyncBloc.close()` cierra el stream de `SyncService`, que es singleton.

### Panel global
- **B14 [C]** `updateTenant`, `updateBrand` y `updateTenantUser` pasan parámetros que el SQL no usa; `postgres` 3.9.0 lanza error.
- **B15 [C]** La auditoría guarda `Map.toString()` como `jsonb` (no es JSON válido).
- **B16 [C]** La contraseña temporal de un negocio nuevo no se muestra; el restablecimiento tampoco la devuelve. No hay pantalla para cambiar la contraseña.

### Datos y pantallas
- **B17 [C]** “Órdenes Registradas” cuenta todas las transacciones, gastos incluidos, de todo el historial.
- **B18 [C]** Los formularios de montos muestran `$` en lugar de `Q`.
- **B19 [C]** Un cupón con fecha elegida vence al comenzar ese día, no al terminar.
- **B20 [C]** El canje no se vincula a cliente, venta ni historial.
- **B21 [C]** Clientes ordenados de Z a A (`sortByNameDesc`).
- **B22 [C]** Datos demo de estilo dominicano (teléfonos 809, montos en RD$ en el guion) y `DOP` por defecto en backend.

## 3. Riesgos de seguridad e integridad

| ID | Riesgo | Base |
|---|---|---|
| R01 | Datos locales sin `tenantId`: dos negocios en un dispositivo ven los mismos datos | [C] |
| R02 | Credenciales `test`/`test` y demo sembradas en toda compilación; `DEMO_SEED` es `true` por defecto | [C] |
| R03 | Superadministrador `admin@admin.com` / `admin123` y secreto JWT con valores por defecto | [C] |
| R04 | Un negocio suspendido puede seguir iniciando sesión | [C] |
| R05 | El correo es único solo por negocio, pero el login busca solo por correo | [C] |
| R06 | Roles `owner`/`staff` sin aplicar en la API | [C] |
| R07 | `customer_id` de citas y canjes no se valida contra el negocio | [C] |
| R08 | Contraseñas locales con FNV-1a de 32 bits | [C] |
| R09 | Sin límite de intentos, CORS `*`, sin TLS, tokens de refresco no revocables | [C] |
| R10 | Dinero en `double` en Dart y en el backend | [C] |
| R11 | Montos y puntos negativos sin validar en servidor | [C] |
| R12 | Release firmado con la clave de depuración | [C] |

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
- Backend Dart Frog con SQL directo en servicios; JWT separado para negocio y plataforma; 5 migraciones sin herramienta de control de versiones.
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

Complejidad: S, M, L, XL. Salvo NLP-001 (ver §9), todas las tareas: **avance = pendiente; QA = no ejecutado**.

### Sprint 1 — Estabilización

| ID | Historia | Requisitos técnicos | Criterios de aceptación | Dep. | Pri | C |
|---|---|---|---|---|---|---|
| NLP-001 (implementado, pendiente de aprobación; ver §9) | Como desarrollador, quiero que el proyecto compile | Regenerar Isar; migrar imports a `material_ui`; fijar su versión; excluir `backend/` del análisis raíz | Análisis sin hallazgos, 22/22, APK compila | — | P0 | S |
| NLP-002 | Como equipo, quiero probar el backend | PostgreSQL local, runner de migraciones, pruebas de API | Migraciones desde cero y pruebas repetibles | Autorización | P0 | M |
| NLP-003 | Como dueño, quiero entrar con mi cuenta real | Login remoto, sesión offline, refresh, `INTERNET`, contraseña temporal visible (B01, B03, B12, B16) | Negocio creado en el panel entra, también sin red después | 002 | P0 | L |
| NLP-004 | Como negocio, quiero que mis datos sean solo míos | `tenantId` en Isar y cola, migración sin pérdida (R01, B11) | Dos negocios en un equipo no se mezclan | 001 | P0 | L |
| NLP-005 | Como sistema, quiero credenciales seguras | Quitar valores por defecto y demo en release, hash fuerte, suspensión, correo, roles (R02–R09) | Arranque falla sin secretos; pruebas de acceso denegado pasan | 003 | P0 | L |
| NLP-006 | Como dueño, quiero que mis cambios lleguen a la nube sin duplicarse | IDs del cliente, idempotencia, contratos, `changes`, cola atómica, ciclo de `SyncBloc` (B02, B04–B10, B13) | Crear sin red, reconectar: un solo registro en ambos lados | 002–004 | P0 | XL |
| NLP-007 | Como dueño, quiero ver el estado de sincronización | Indicador, reintento de fallidas | Ningún fallo queda oculto | 006 | P1 | M |
| NLP-008 | Como administrador, quiero editar negocios y marcas | Corregir B14, B15 | Editar y auditar sin errores | 002 | P1 | S |
| NLP-009 | Como dueño, quiero montos exactos en quetzales | Centavos `int`, `NUMERIC`, `Q`, migración, datos demo GT (R10, R11, B18, B22) | Sumas exactas; sin `$` ni `DOP` | 002, 004 | P0 | L |
| NLP-010 | Como cajero, quiero cifras y cupones correctos | B17, B19, B21 | Pruebas de cada caso | 001 | P1 | S |
| NLP-011 | Como equipo, quiero documentación fiel | Actualizar AGENTS.md, README, guion | Sin contradicciones con el código | 006 | P2 | S |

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

## 9. NLP-001 — resultados verificados

Rama: `feature/nlp-001-baseline` · Sin commits · Autorrevisión (sin revisor independiente) · **Veredicto QA: PASS** para el alcance de NLP-001. No cubre backend con base de datos, autenticación, aislamiento ni sincronización, que siguen BLOCKED.

### Cambios
- `build_runner`: 0 archivos generados. Los dos `.g.dart` de sincronización ya estaban regenerados (sin preparar) antes de empezar NLP-001.
- Migración a `material_ui` en 7 archivos pendientes; versión fijada en `1.14.0`.
- `backend/**` excluido del análisis raíz; `backend/analysis_options.yaml` conserva su análisis propio.
- Navegación inferior: se restauró la protección de texto (`FittedBox`, una línea).
- Dashboard: se restauró `Expanded` en “Movimientos recientes” (desbordaba a 320 dp). Ambas protecciones se habían quitado en los cambios preparados previos.
- Se quitó un import sin uso en `test/widget_test.dart`.
- Nuevas pruebas: `test/features/auth/home_page_navigation_test.dart` (320, 360 y 411 dp × texto 1.0, 1.3 y 2.0).
- Flutter 3.50.0 y la configuración FVM no se modificaron.

### Comprobaciones [E]
| Comprobación | Resultado |
|---|---|
| `flutter pub get` | PASS (21 paquetes tienen versiones nuevas no compatibles) |
| `flutter analyze` | PASS, sin hallazgos |
| `flutter test` | PASS 31/31 |
| `flutter build apk --debug` (marca por defecto y `BRAND=barberia`) | PASS; 3 avisos de Java por `source`/`target` 8 |
| `dart analyze` en `backend/` | 1 aviso informativo que ya existía (`bootstrap_service.dart:17`) |
| Pruebas del backend | No existen |

### Diseño adaptable en emulador (Android 14, variante `barberia`)
- La app limita el texto a 1.3, así que el 200 % del sistema se muestra como 130 %.
- Navegación inferior: una línea en 320 y 360 dp, con 100 %, 130 % y 200 %, en las cuatro pestañas.
- Dashboard a 320 dp: el desbordamiento de 20–27 px desapareció tras la corrección.
- La comprobación del dashboard tras la corrección se repitió solo a 320 dp; 360 dp ya no desbordaba y está cubierto por las pruebas.
- El registro de `logcat` no sirvió para detectar desbordamientos; se revisaron capturas.
- No se probó en un teléfono físico ni se midió rendimiento.

### Deuda registrada (no corregida)
- A 320 dp los montos de la tarjeta de balance se juntan y las etiquetas de las tarjetas se cortan (“Ingre…”).
- Con texto grande se truncan nombres en Citas y textos en Clientes y Cupones.
- Cambios preparados previos: se quitó `Expanded` en “Escalafón de Niveles” (lealtad), los botones “Verificar” y “Nueva Campaña” perdieron su altura mínima táctil, y varios tokens `AppSpacing` se cambiaron por números.
- Persisten todos los hallazgos B01–B22 y R01–R12.
