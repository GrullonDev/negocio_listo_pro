# QA — Seguimiento de la revisión de PR #4

**Veredicto de la autorrevisión: PASS** · 2026-12-30 · Base: `ebfb265`

> **Autorrevisión** de quien implementó. El veredicto independiente, sobre el commit exacto, se anota en el pull request.

## Alcance

- PostgreSQL usa un volumen externo indicado en `DATABASE_VOLUME`. `tool/database_volume.dart` lo consulta o crea; no borra ni elige entre varios.
- `tool/check_database.dart`, de solo lectura, sustituye a la siembra como prueba de conexión.
- Las herramientas de `tool/` exigen `DATABASE_HOST` y `DATABASE_NAME`.
- El migrador compara el esquema antes de registrar cada archivo y también cuando no hay nada pendiente.
- Isar fijado en 3.4.1.
- El título del escalafón de fidelidad vuelve a ajustarse al ancho.

## Resultados

macOS, Flutter 3.50.0 / Dart 3.14.0, PostgreSQL 16 desechable en contenedor, solo datos sintéticos.

| Comprobación | Pasan | Fallan | Omitidas |
|---|---|---|---|
| Backend | 150 | 0 | 10 |
| App | 55 | 0 | 4 |

- 34 pruebas nuevas en el backend y 7 en la app.
- `dart analyze` y `flutter analyze`: sin hallazgos.
- `build_runner` no cambia el código generado.
- Protecciones retiradas a propósito, todas detectadas: solo lectura, destino explícito, comparación del esquema, revisión de lo registrado y el ajuste del título (falla con texto x2.0).
- A mano con Podman, con volúmenes `nlpqa_` creados y borrados para la prueba: ninguno, uno, varios, creación y negativa a crear; motor ausente. `compose config` con y sin `DATABASE_VOLUME`.
- `compose up` real con `podman-compose`: una base creada con el `compose.yaml` anterior desde otra carpeta conserva sus 250 filas al indicar su volumen. Sin `DATABASE_VOLUME`, o con un nombre inexistente, no arranca ni crea nada. `down -v` no borra el volumen.

## Límites

- El migrador necesita permiso `CREATE` en la base, también sin nada pendiente.
- La comparación no revisa disparadores, permisos, propietarios, intercalaciones ni datos. Una restricción o índice único añadido a mano se informa como diferencia.
- Volver a una versión anterior: ver `backend/README.md`.

## No comprobado

- Docker, Windows y Linux.
- La actualización de una instalación real.
- La app en teléfono o emulador.
