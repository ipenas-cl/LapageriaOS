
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
