# FS-04: `fs cp`, `fs mv` atómico COW y `fs rm -r` seguro en FS v2

Rama `fs-04`, empezada desde `9e47e80` (main, PR 90: ZONA-QUOTA-01). Sin push
ni PR. Pin de Copihue sin cambios (`COPIHUE_COMMIT ?= v0.45.34`). Sin Python:
kernel en Copihue, pruebas en bash. Sin cambios en el formato del disco (FS v2:
`AFS1` v2, `AINO`, snapshots). `kernel.lap` sigue con **62 `import`** (63
archivos fuente, tope 64): ningún `*_img.lap` nuevo; todo el código nuevo va en
`fs.lap` y `shell.lap`. Detalle en `docs/fs.md` («Copiar y mover (FS-04)»,
«Borrado recursivo (`fs rm -r`)», «Prueba FS-04»).

## Qué hay

- **`fs cp <origen> <destino>`** (`fs_cp`): copia un archivo regular, chico o
  con bloque indirecto (hasta 72 KiB). Lee cada bloque con su CRC
  (`fs_read_ino`) y escribe bloques e inodo nuevos (`fs_file_store`), en un
  solo commit. Un destino que ya es archivo se reemplaza (copy-on-write: la
  entrada pasa al inodo nuevo y `fs_gc` libera el viejo si nadie más lo usa).
  El origen, sus bloques y los snapshots no se tocan; la copia no comparte
  bloques con el origen.
- **`fs mv <origen> <destino>`** (`fs_mv`): mueve o renombra un archivo o un
  directorio con todo lo de abajo, también entre directorios distintos, sin
  copiar datos (la entrada nueva apunta al mismo inodo). `fs_publish` se parte
  en **`fs_climb`** (reescribe la cadena de directorios hasta una raíz nueva,
  en memoria) + `fs_gc` + `fs_commit`. `fs mv` sube dos veces (sacar el
  origen; en ese árbol intermedio, poner el destino) y publica **un solo
  superbloque**. Hasta ese commit el disco tiene el árbol de antes.
- **Validación antes de asignar.** Todo se mira en el árbol vivo sin escribir;
  un error a mitad de camino (disco lleno) no publica: el superbloque del
  disco no cambia y los bloques escritos siguen libres en su bitmap. Ni árbol
  a medias ni bloques filtrados.
- **Cuota de zona** (ZONA-QUOTA-01): `fs cp` y `fs mv` hacia
  `/zonas/<nombre>/...` de una zona viva con `dquota` cuentan antes de asignar
  (`fs_write_delta` en cp; en mv, lo que alcanza el origen, más un bloque si
  el directorio crece, menos lo que se pisa). Dentro de la misma zona, mv no
  se cuenta.
- **`fs rm -r`**: revisado, sin cambios de código. Ya rechaza `/` (21),
  `/zonas` y `/zonas/<nombre>` (22) y componentes vacíos, `.` o `..` (23)
  antes de tocar el disco, da 7 si no existe, desenlaza en un solo commit y
  libera por alcanzabilidad (`fs_gc` / `fs_reach_run`) solo lo que ni la raíz
  viva ni un snapshot alcanzan, con el mapa `fs_reach` y la pila fija
  `fs_stk[1100]` en `.bss` (cada bloque entra una vez; tope 1024 bloques).
  `zone rm` y `tests/qemu_fs3_test.sh` siguen igual.
- **Shell**: `fs cp ok` / `fs mv ok`, o `fs cp|mv fail <código> <motivo>`
  (`fs old version` para el 12). Entran en `bg_cmd_ok`, bajo `LK_FS` como
  `fs write` y `fs rm`.

## Códigos (regla `sshhole`)

| Código | Motivo | Causa |
|---|---|---|
| 11 | `argumentos` | falta una ruta, sobra un argumento, ruta de más de 63 bytes |
| 21 / 31 | `origen-raiz` / `destino-raiz` | `/` |
| 22 / 32 | `origen-zona` / `destino-zona` | `/zonas` o `/zonas/<nombre>` |
| 23 / 33 | `origen-componente` / `destino-componente` | componente vacío, `.` o `..` |
| 30 / 40 | `origen-nombre` / `destino-nombre` | nombre que el fs no acepta (más de 15 bytes, más de 8 niveles) |
| 7 | `origen-inexistente` | el origen no existe |
| 41 | `destino-sin-padre` | el padre del destino no existe |
| 42 | `destino-padre-archivo` | el camino del destino pasa por un archivo |
| 34 | `origen-directorio` | `cp` de un directorio |
| 35 | `destino-directorio` | `cp` sobre un directorio |
| 36 | `archivo-sobre-directorio` | `mv` de un archivo sobre un directorio |
| 37 | `directorio-sobre-archivo` | `mv` de un directorio sobre un archivo |
| 14 | `directorio-no-vacio` | `mv` sobre un directorio con contenido |
| 38 | `dentro-de-si-mismo` | `mv` de un directorio dentro de sí mismo o de su subárbol |
| 43 | `directorio-lleno` | el directorio destino ya tiene 64 entradas |
| 44 | `cuota-de-zona` | no cabe en la cuota de disco de la zona destino |
| 6 | `sin-espacio` | disco sin bloques libres |
| 5, 8, 1..4 | `crc`, `fs-roto`, `disco` | los de siempre |

`fs rm -r`: 21, 22, 23 (`fs rm -r refused: ...`), 7 (`fs fail 7`).

## `tests/qemu_fs04_test.sh`

`make qemu-fs04-test`, también en `make qemu-test`. **12 `ok`, 0 FAIL.** La
generación publicada se lee del `data.img` (offset 8 de los LBA 4 y 6) para
comprobar un commit por operación y ninguno por rechazo.

1. (A1) `fs cp` chico: contenido, inodo y bloque propios, +3 bloques;
   independencia y snapshot (`fs diff` exacto).
2. (A2) `fs cp` de 14 KiB con indirecto: mismo CRC, 28 bloques propios, +30;
   cambiar copia u origen no toca al otro; `fs rollback` trae el patrón.
3. (A3) `fs cp` sobre un archivo existente: reemplazo en un commit.
4. (A4) 14 rechazos de `fs cp` con su código, sin publicar.
5. (A5) directorio de 64 entradas: 43 para cp y mv; renombrar adentro entra.
6. (A6) disco lleno: 6 para cp y mv, generación y scrub iguales, `huerfanos=0`.
7. (B1) `fs mv` de archivo (mismo inodo) y de directorio con 12 KiB entre
   subdirectorios con snapshot encima (+4, `fs diff` exacto), renombre.
8. (B2) 23 rechazos de `fs mv` (16 códigos distintos), sin publicar.
9. (B3) `fs mv` sobre directorio vacío; todo persiste tras reiniciar QEMU.
10. (C) `fs rm -r` con snapshot: libera exactamente 6, `solo_snaps=52`,
    snapshot intacto (`fs diff`, `fs snap`, `fs rollback` 20 KiB); al borrar
    el snapshot vuelve a 6; rechazos sin publicar.
11. (D) cuota de zona: 44 para cp y mv que no caben; con más cuota, entra.
12. Cierre.

## Batería

`make all && make qemu-test` (OVMF de Homebrew, UEFI incluido): **393 `ok`,
0 `FAIL`, 0 `SKIP`**, salida 0 (41 min); 12 de ellos son de
`qemu_fs04_test.sh`. Las únicas apariciones de «FAIL» están dentro de líneas
`ok` (las `uefi: FAIL step=...` esperadas). `make qemu-fs04-test`, `make qemu-fs3-test` (12 `ok`) y
`make qemu-fs03-test` también pasan solos.

## Tamaños

`make all`, Copihue v0.45.34.

| | `9e47e80` | `fs-04` |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 891172 B | 900096 B, 1758 sectores (tope 8192) |
| `.bss` | 1071297 B | 1071617 B |
| fin de imagen | `0x5df1e5` | `0x5e1601` (tope `0x800000`) |

## Qué queda fuera

- `fs cp` no copia directorios (no hay `cp -r`); `fs mv` no pisa un directorio
  con contenido.
- La cuota de `fs mv` hacia una zona es una cota: cuenta todo lo que alcanza
  el origen aunque parte ya esté en la zona. `fs write` y `fs append` del shell
  siguen sin mirar la cuota.
- Una entrada movida o renombrada va al final de su directorio.


# HTTP-02: archivos de /www y observabilidad en vivo (/zonas, /fs) en httpd

Rama `http-02`, desde `a33aacb` (main, PR 89: RED-04). Sin push ni PR. Pin de
Copihue sin cambios (`COPIHUE_COMMIT ?= v0.45.34`). Nada de Python: kernel y
httpd en Copihue, prueba en bash. Ningún `import` ni `*_img.lap` nuevo:
`grep -c '^import ' src/kernel/copihue/kernel.lap` sigue en **62**.

## Inventario (cómo estaba en `a33aacb`)

- **httpd.lap**: `/` (página fija con el lema y `sitio`), `/estado`, 404,
  501, 400. Lee archivos solo con la syscall 7: nombre de 16 bytes y 64 bytes
  de datos, sin directorios útiles para un sitio.
- **usermode.lap**: `sys_user` → `lk_sys_enter` → `sys_body` →
  `lk_drop_owner`; números hasta el 32.
- **lock.lap**: la 6 y la 7 toman `LK_FS | LK_ZONE` juntos al entrar; orden
  estricto FS → ZONE → NET → CON.
- **zone.lap / zman.lap**: `zone_gate` niega con -1 todo número fuera de la
  máscara; un manifiesto no puede pedir nada desde el 32. La prueba de
  ataques de zona (`zona.lap`, `qemu_shell_test.sh`) exige -1 en cada número
  fuera de la máscara y `niega=91` exacto.
- **fs.lap**: `fs_walk`, `fs_dt_find`, `fs_ino_load`, `fs_ino_blocks`; error
  7 no existe, 13 tipo, 11 ruta, 8 roto; `blk_read` da 5 si el CRC no calza.

## Diseño

- **Syscall 33 `www_read(buf, max, off) -> (bytes, tamaño)`** (zone.lap). La
  ruta, relativa a `/www`, en la página de E/S + `0x800`. El kernel la
  revalida (`www_rel_ok`) y arma `/www/<ruta>` o, en una zona,
  `/zonas/<nombre>/www/<ruta>`. Copia hasta 4096 bytes desde `off`
  directo al búfer del usuario (`uptr_range_ok`); httpd manda el archivo de a
  trozos. Códigos propios: -5 E/S, -7 no existe, -13 ruta, -14 búfer, -19 sin
  FS v2, -20 nombre del medio no es directorio, -21 directorio, -22 args.
- **Syscall 34 `obs(tipo, buf, max)`**: registros binarios de las zonas vivas
  (tipo 1) y del superbloque vivo (tipo 2); httpd los formatea en texto.
- **Zonas**: las dos son bits normales de la máscara. `zone create` no las
  da; un manifiesto puede pedir la 33 (`zm_sys_allowed`), nunca la 34. Así la
  34 es solo de la global y la prueba de ataques de zona sigue viendo -1 en
  todo número que no tiene (un primer intento con códigos propios rompía
  `niega=91`; se descartó).
- **Candados**: las dos con `LK_FS | LK_ZONE` en `lk_sys_mask`, como la 6 y
  la 7: se toman juntos al entrar, en orden, y no duermen. `lock` queda con
  `viejos=0 bug=0 desorden=0` en la prueba.
- **httpd**: `/estado`, `/zonas`, `/fs` se enrutan antes que `/www`. `/` sirve
  `/www/index.html` o, si no existe / no hay FS v2 / la zona no tiene la 33,
  la página de siempre. Validación estricta antes del FS (`ruta_ok`).

| Hecho | HTTP |
|---|---|
| ruta mala (`..`, `.`, `//`, `\`, `%`, `#`, control, NUL, >= 0x7f, consulta en archivo, > 63 bytes, nombre > 15) | 400 |
| directorio; zona sin la 33; `/zonas` o `/fs` fuera de la global | 403 |
| no existe (o nombre del medio es archivo, o sin FS v2) | 404 |
| error de disco (CRC), código inesperado | 500 |
| `/fs` sin FS v2 | 503 |

## Prueba

`tests/qemu_http02_test.sh` (en `make qemu-test` después de
`qemu_http_test.sh`; también `make qemu-http02-test`). Pasos (a)–(h), detalle
en docs/red.md, «HTTP-02». Arma `/www` con `fs mkdir`/`fs write` desde el
shell, compara `/fs` con `fs stat` y `/zonas` con `zone ls`, provoca un 500
real con `fs corrupt`, manda 26 rutas malas en crudo con socat (curl
normaliza `..`) y prueba una zona sin la 33 y otra con manifiesto que la pide
(IP 10.0.2.16, en segundo plano).

**Contra la base `a33aacb`** (la imagen compilada del árbol limpio antes de
cualquier cambio, guardada aparte) **falla** con salida 1 en (a):

```
FAIL: cuerpo: esperaba [<h1>hola desde www</h1>], llegó [<!DOCTYPE html>|<html><head>...
```

En `http-02`: `qemu_http_test.sh` pasa sin cambios (`freed=13`: httpd pasa de
4 a 7 páginas) y `qemu_http02_test.sh` pasa entero.

`make qemu-test` completo, con UEFI (`OVMF_CODE=/opt/homebrew/share/qemu/edk2-x86_64-code.fd`):
**378 `ok`**, 0 FAIL, 0 SKIP.

| | `a33aacb` | HTTP-02 |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 883056 B | 936310 B (+53254, casi todo la imagen de httpd), 1829 sectores (tope 8192) |
| `.bss` | 1071257 B | 1071449 B (+192) |
| fin de imagen | `0x5dd209` | `0x5ea2cf` (tope `0x800000`) |
| `httpd.axe` | 9097 B, 4 páginas | 18144 B, 7 páginas |

## Qué NO se hizo

- Sin listado de directorios, sin `Range`, sin `If-Modified-Since`, sin
  percent-decoding (un `%` es 400 a propósito).
- `/fs` da el bitmap (total, usados, libres) y los snapshots; el desglose
  vivo / solo snapshots / huérfanos sigue en `fs stat` del shell (necesita el
  barrido entero).
- Si el archivo cambia entre dos trozos, httpd corta la conexión (el cliente
  ve menos bytes que `Content-Length`), nunca mezcla archivos.
