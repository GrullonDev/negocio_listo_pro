# QA — Seguimiento de la revisión de PR #4

**Veredicto de la autorrevisión: PASS** · 2026-12-31 · Base: `ebfb265`

> **Autorrevisión** de quien implementó. El veredicto independiente, sobre el commit exacto, se anota en el pull request.

## Alcance

- PostgreSQL usa un volumen externo indicado en `DATABASE_VOLUME`. `tool/database_volume.dart` lo consulta o crea; no borra ni elige entre varios. Si hay volúmenes que no reconoce, los enumera y solo crea con `--confirm-new`.
- `tool/check_database.dart`, de solo lectura, sustituye a la siembra como prueba de conexión.
- Las herramientas de `tool/` exigen `DATABASE_HOST`, `DATABASE_PORT` y `DATABASE_NAME`, y muestran el destino.
- `migrate.dart` informa los errores con el archivo y el código SQLSTATE, sin traza ni texto del servidor.
- El migrador se detiene sin cambiar nada si `tenants` y `users` están en otro esquema de `search_path`, también cuando hay un juego vacío delante de otro con negocios. Un archivo rechazado tampoco deja `schema_migrations`.
- La comparación rechaza además tablas `UNLOGGED` o particionadas, herencia, seguridad por filas, reglas, disparadores de más activos o distintos, claves foráneas desactivadas y otra intercalación. Añadidos a mano solo admite columnas que no sean de dominio ni generadas y no obliguen a dar un valor, e índices no únicos sobre columnas.
- `check_database.dart` solo consulta el primer esquema de `search_path`, lo muestra y avisa si los datos están en otro.
- Las diferencias no muestran expresiones de la base real, solo nombres, tipos y columnas.
- Si falla la creación de un volumen, la herramienta avisa de que puede existir.
- El migrador compara el esquema antes de registrar cada archivo y también cuando no hay nada pendiente.
- Isar fijado en 3.4.1.
- El título del escalafón de fidelidad vuelve a ajustarse al ancho.

## Resultados

macOS, Flutter 3.50.0 / Dart 3.14.0, PostgreSQL 16 desechable en contenedor, solo datos sintéticos.

| Comprobación | Pasan | Fallan | Omitidas |
|---|---|---|---|
| Backend | 197 | 0 | 10 |
| App | 55 | 0 | 4 |

- 81 pruebas nuevas en el backend y 7 en la app. La app no cambió desde sus cifras.
- `dart analyze` y `flutter analyze`: sin hallazgos.
- `build_runner` no cambia el código generado.
- Protecciones retiradas a propósito, todas detectadas: solo lectura, destino y puerto explícitos, comparación del esquema, revisión de lo registrado, cada comprobación añadida, otro esquema, registro dentro de la transacción, mensajes de error, confirmación del volumen y el ajuste del título (falla con texto x2.0).
- A mano con Podman, con volúmenes `nlpqa_` creados y borrados para la prueba: ninguno, uno, varios, creación y negativa a crear; volúmenes no reconocidos, con y sin `--confirm-new`; motor ausente. `compose config` con y sin `DATABASE_VOLUME`.
- `compose up` real con `podman-compose`: una base creada con el `compose.yaml` anterior desde otra carpeta conserva sus 250 filas al indicar su volumen. Sin `DATABASE_VOLUME`, o con un nombre inexistente, no arranca ni crea nada. `down -v` no borra el volumen.
- Las órdenes de copia (`pg_dump` y `podman cp`) se ejecutaron en macOS contra un contenedor desechable.

## Límites

- El migrador necesita permiso `CREATE` en la base, también sin nada pendiente.
- La comparación no revisa permisos (`GRANT`), propietarios ni datos. Una restricción o índice único añadido a mano se informa como diferencia.
- No se detecta un valor por defecto que falle al ejecutarse ni tablas propias con claves foráneas hacia las de la app. Un índice adicional sobre texto muy largo puede rechazarlo.
- No se comparan publicaciones ni el cuerpo de las funciones de disparador.
- La detección de otro esquema solo mira `tenants` y `users`: otras tablas repartidas entre esquemas no se detectan.
- La detección de otro esquema reconoce `tenants` y `users` juntas: otra aplicación con esas tablas en la misma base bloquea una instalación nueva hasta separarlas.
- Con las tablas en dos esquemas y negocios en ambos, se usa el primero sin avisar. Si el usuario no puede leer el otro, tampoco se detecta.
- Una restricción de más se informa si su definición difiere de las esperadas, aunque exija lo mismo; una idéntica no.
- Volver a una versión anterior: ver `backend/README.md`.

## No comprobado

- Docker, Windows y Linux.
- La actualización de una instalación real.
- Las órdenes de copia de seguridad en PowerShell, y `podman volume export`.
- El fallo de creación de un volumen con un motor real: solo con un motor simulado.
- La app en teléfono o emulador.
