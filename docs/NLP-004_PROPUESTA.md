# NLP-004 — Aislamiento de datos por negocio (propuesta)

Estado: **pendiente de aprobación; no implementado** · Autor: Claude Code (autorrevisión) · 2026-12-29

Etiquetas: **[E]** comprobado ejecutando · **[C]** verificado leyendo el código.

> El repositorio es público y este documento describe fallos sin corregir. Haga
> privado el repositorio antes de publicarlo, o no lo versione todavía.

## 1. Situación actual

### App
- Una sola base Isar para credenciales, sesión y datos de todos los negocios [C].
- Ningún registro de finanzas, citas, clientes (con puntos) ni cupones guarda el negocio; las consultas no filtran [C]. Un segundo negocio ve y modifica lo del primero [E].
- El código de cupón es único para todo el dispositivo [E].
- Las operaciones de sincronización guardan `tenantId`, pero la cola no filtra por él [E]. Hoy el inicio de sesión es local y no se encola nada [C].
- Los cursores sí se guardan por negocio; la descarga escribe registros sin dueño y usa un `tenantId` mutable que puede cambiar a mitad de la descarga [C].
- `SessionContext` es un singleton mutable; los repositorios lo leen en cada llamada [C].
- Al cerrar sesión se borra la sesión guardada y se destruye `HomePage` con sus BLoC, pero `SyncService` es singleton y no se detiene de forma ordenada; no se borran tokens de API [C].
- Las credenciales demo se siembran siempre, incluso con `DEMO_SEED=false`; los datos demo se siembran por defecto y sin negocio [C].
- `DEMO_RESET=true` **borra todos los datos de negocio del dispositivo** [C].

### Backend
- El negocio sale del token y las consultas principales filtran por él: otro negocio no puede listar, leer ni modificar clientes, citas, puntos ni cupones por id, y un `tenant_id` enviado por el cliente se ignora [E].
- Fallos confirmados [E]: citas y canjes aceptan un cliente ajeno; la clave de canje se busca sin filtrar y revela el cupón de otro negocio; la clave de un movimiento es su id global, así que la de B se descarta con respuesta 201.
- `sync/changes` no obtiene el negocio y responde 500 [E]. Al arreglarlo debe usar el del token.
- El login busca el correo en todos los negocios y toma el primero [C].

## 2. Alternativas para la app

| Criterio | A: `tenantId` en cada registro | B: una base Isar por negocio | C: B más `tenantId` por registro |
|---|---|---|---|
| Aislamiento | Depende de filtrar cada consulta | Estructural | Estructural y verificable |
| Riesgo de fuga accidental | Alto: un filtro olvidado basta | Bajo | El más bajo |
| Sin conexión | Igual | Igual | Igual |
| Migración de datos existentes | Cambia esquema y requiere asignar dueño a todo | Puede dejar la base actual intacta | Como B |
| Rendimiento | Índices compuestos; una base que crece | Bases pequeñas; abrir y cerrar al cambiar | Como B, registros algo mayores |
| Sincronización | Filtrar cola, cursores y upserts | Cola y cursores separados solos | Como B |
| Códigos de cupón por negocio | Rehacer índices únicos | Resuelto sin cambios | Resuelto |
| Mantenimiento | Cada consulta nueva es un riesgo | Ciclo de vida de la base en un punto | Más código que B |

**Recomendación: B**, con un registro de dueño dentro de cada base que se comprueba al abrirla. No se recomienda C por ahora: obliga a tocar todos los esquemas y consultas para una segunda barrera.

## 3. Diseño propuesto

- **Base del dispositivo** (la actual `default`): credenciales, sesión y registro de migración.
- **Base por negocio** (`t_<hash del tenantId>`): movimientos, citas, clientes, cupones, cola, cursores y un registro `propietario`. Si el propietario no coincide con la sesión, no se usa.
- **Ámbito de sesión** (scope de GetIt): al autenticar se abre la base y se crean datasources, repositorios y sincronización con el `tenantId` fijado al construirlos. La interfaz no se muestra hasta que la base está abierta.
- **Cierre de sesión**, en orden: detener el temporizador; esperar la sincronización en curso; cerrar rutas y diálogos; cerrar BLoC; descartar el ámbito; cerrar la base; borrar tokens.
- **Sincronización**: cada instancia solo ve su cola y sus cursores; antes de enviar se comprueba que el token pertenece a ese negocio.
- **Demo**: datos demo solo en las bases de los negocios demo. `DEMO_RESET` limitado a ellas.
- El negocio inactivo no sincroniza hasta que vuelva a iniciar sesión.

## 4. Migración y recuperación

Principio: **los datos actuales no tienen dueño demostrable.** No se asignan, borran ni sobrescriben solos.

1. Antes de abrir nada nuevo, copiar la base actual (`copyToFile`) y guardar conteos por colección. Si la copia o la verificación fallan, no continuar.
2. La base actual queda como base del dispositivo. Sus colecciones de negocio pasan a **cuarentena**: la app no las muestra ni las modifica.
3. Los registros demo (ids `demo-*`) se identifican y no se ofrecen para importar.
4. Si quedan datos reales, mostrar “Datos anteriores sin negocio asignado” con conteos. El usuario puede importarlos en su negocio, dejarlo para después o exportarlos.
5. Importar **copia**, nunca mueve; requiere volver a escribir la contraseña; queda registrado y solo un negocio puede reclamarlos.
6. La importación es reanudable: cada registro tiene clave estable y se verifica por conteos antes de marcarla como completa.
7. Los originales y la copia se conservan hasta que usted autorice otra cosa.

Recuperación: borrar solo la base de negocio recién importada y repetir desde los originales. Una versión anterior de la app sigue leyendo la base antigua, pero **no verá** lo creado después de la actualización.

## 5. Backend

- El negocio sale **solo** del token verificado. Ninguna ruta lee `tenant_id` del cuerpo ni de la URL (salvo el panel de plataforma, que exige `super_admin`).
- **Servicio**: antes de insertar, comprobar que `customer_id` y `coupon_id` pertenecen al negocio, en la misma sentencia o transacción.
- **Base (migración 006)**: `UNIQUE (id, tenant_id)` en `customers`, `coupons` y `users`; claves foráneas compuestas desde `bookings`, `loyalty_events`, `coupon_redemptions` y `refresh_tokens`.
- **Idempotencia**: `UNIQUE (tenant_id, idempotency_key)`; los movimientos usan una columna propia en lugar del id.
- **Datos existentes**: la migración primero cuenta las filas que violan las reglas y se detiene si hay alguna. No borra ni corrige.
- **Errores**: un id ajeno responde igual que uno inexistente (404), sin revelar datos.
- Más adelante (NLP-005): usuario de base sin superusuario; con él se podría añadir Row-Level Security.

## 6. Criterios de aceptación

| # | Escenario | Verificación |
|---|---|---|
| 1 | A crea datos sin conexión | Quedan en la base de A |
| 2 | B inicia sesión en el mismo dispositivo | Abre su propia base |
| 3 | B no accede a datos de A | Listas, totales, cupones y puntos en cero; ids de A no existen para B |
| 4 | Volver a A | Recupera exactamente sus datos |
| 5 | Operaciones pendientes | Siguen en la cola de A; B no las envía |
| 6 | Sincronización fallida | No expone ni mueve registros de otro negocio |
| 7 | Cerrar sesión | No queda pantalla, diálogo, BLoC ni consulta con datos anteriores |
| 8 | Referencias cruzadas de cliente | El backend responde 404 y la base las rechaza |
| 9 | Peticiones cruzadas | 404/401; claves de idempotencia independientes |
| 10 | Reiniciar la app | Restaura el negocio correcto |
| 11 | Migración | Conteos originales intactos; nada asignado sin confirmación; interrupción recuperable |

Además: análisis sin hallazgos y todas las pruebas de aislamiento sin omitir.

Ya existen pruebas del comportamiento actual en `test/features/tenant_isolation/` y en `backend/test/integration/api_test.dart`. Las omitidas deben pasar a activas. Los escenarios 6, 7 y 11 necesitan la arquitectura nueva y se escribirán con ella.

## 7. Dependencias, tamaño y orden

| Parte | Contenido | Tamaño |
|---|---|---|
| 004a | Ámbito de sesión y base por negocio | L |
| 004b | Copia, cuarentena e importación de datos anteriores | M |
| 004c | Backend: migración 006, servicios e idempotencia | M |

- Depende de NLP-001 (completada) y NLP-002 (para 004c). 004c es independiente de la app.
- Orden propuesto: 004c, 004a, 004b. **004a no debe publicarse sin 004b**, o los datos anteriores dejarían de verse.
- R07, R13 y R14 pasan de NLP-005/006 a NLP-004.
- NLP-003 deberá unir los ids locales (`tenant-test`, `tenant-demo`) con los UUID del servidor.

## 8. Decisiones que necesito

1. ¿Hay algún dispositivo con datos reales? Define cuánto probar la importación.
2. ¿Quién puede reclamar los datos anteriores? Hoy solo existen las cuentas sembradas, así que cualquier dato real se registró con una de ellas.
3. ¿Correo único en toda la plataforma, o el login pide además el negocio? Se recomienda único.
4. ¿Permitir la copia de seguridad automática de Android sobre estas bases? Hoy está permitida por defecto [C].
