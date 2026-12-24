# ZONA-QUOTA-01: cuota de bloques en disco por zona

Rama `zona-quota-01`, empezada desde `44cfa71` (main, PR 88: FS-03 con
ZONA-PERSIST-01). Sin push ni PR. Pin de Copihue sin cambios
(`COPIHUE_COMMIT ?= v0.45.34`). Sin Python: kernel en Copihue, pruebas en
bash. Sin cambios en el formato del disco (FS v2). `kernel.lap` sigue con
**62 `import`** (63 archivos fuente, tope 64): ningún `*_img.lap` nuevo; la
prueba usa `fsw`, que ya estaba embebido, con un modo nuevo. Detalle en
`docs/zonas.md` («Cuota de disco») y `docs/fs.md` («Cuota de disco por zona»).

## Qué hay

- **`zone_dquota[8]`** en la tabla de zonas (`zone.lap`); 0 = sin tope.
- **`zone dquota <nombre> <bloques>`** (0..1024) y **`zone dquota <nombre>`**
  (`zone dquota <n> usados=<u> cuota=<q|->`). Solo la zona global (`cmd_zone`
  ya niega a las demás con `zone denied`); entra en `bg_cmd_ok` y toma
  `LK_FS | LK_ZONE`.
- **Aplicación en la syscall 6** (`zone_dq_check`), antes de asignar nada:
  uso = `fs_tree_blocks("/zonas/<nombre>")` (la misma cuenta que `fs stat
  zona`), crecimiento = `fs_write_delta(ruta, largo)` (inodo + datos [+
  indirecto] del archivo nuevo, menos los bloques del que reemplaza, más uno
  si el directorio padre necesita otro bloque). Si `uso + crecimiento >
  cuota`: **-122 `ZONE_E_DQUOTA`**, `niega + 1` y `zone-deny` (sonda 19) con
  `a` = 6, **`b` = 6**. El disco no se toca: el archivo anterior queda igual y
  no se asigna ningún bloque. Un crecimiento <= 0 pasa siempre (la zona puede
  achicarse aunque esté sobre la cuota). La syscall 6 ya tiene `LK_FS |
  LK_ZONE`: la cuenta y la escritura son atómicas.
- **Manifiestos**: `dquota=<1..1024>` en `zone create`; en `/etc/zonas`,
  línea opcional `dquota=` después de `autoboot`, dentro del CRC, escrita
  solo si hay cuota. Un manifiesto de antes (sin la línea) carga con cuota 0;
  una zona sin cuota se guarda byte a byte como antes.
- **Visibilidad**: ` dquota=<q>` al final de `zone ls`; ` cuota=<q>` en
  `fs stat zona <nombre> bloques=<n>`; `zone show` y el archivo guardado con
  `dquota=<q>` (los tres solo con cuota, para no cambiar las salidas de
  siempre).

## Códigos (regla `sshhole`)

| Código | Dónde | Qué |
|---|---|---|
| **-122** `ZONE_E_DQUOTA` | syscall 6 | la escritura pasaría la cuota de disco (ningún otro código del kernel vale -122) |
| -7 | syscall 6 | archivo o directorio inexistente (como antes) |
| -13 | syscall 6 | ruta negada (como antes) |
| -42 | syscall 8 | cuota de páginas (como antes) |
| -5, -8 y demás códigos de fs | syscall 6 | errores del disco o de E/S del fs (p. ej. -5 CRC o E/S, -8 estructura mala) (como antes; si la cuenta de la cuota falla da el mismo código que daría la escritura, nunca -122) |
| **80** `dquota-invalida` | `zone dquota`, manifiestos | valor de cuota mal formado |
| 73 | `/etc/zonas` | clave extra o `dquota` repetida (como cualquier línea de más) |
| 30, 50, 58 | `zone dquota` | zona inexistente; la global; no se pudo contar la raíz |

`zone-deny` `b`: 1 máscara, 2 escape, 4 proceso de otra zona, 5 trazador,
**6 cuota de disco**.

## `tests/qemu_zquota_test.sh`

`make qemu-zquota-test`, también en `make qemu-test`. **11 `ok`, 0 FAIL.** Dos
arranques de QEMU sobre el mismo disco de datos; el programa de la zona es
`fsw` en modo `q` (`modo` = `q<s><nombre>`: escribe `<nombre>` con 48 bytes y
lo relee).

1. Bordes de `zone dquota`: 30, 50, 80 (abc, 1025, 5x, dos valores, -1).
2. Cuota 6 con 4 bloques usados: `a` entra justo (6/6) y se lee bien.
3. `b` pasaría a 8/6: `w=-122`, `niega=1`, un `zone-deny` `a 6 b 6 z 1` en
   `trace dump`, `b` no existe, `a` intacto, `fs scrub ok` y `fs stat` (sin
   las líneas de zona) idéntico al de antes.
4. Reescribir `a` (no crece) pasa en 6/6.
5. `zone save`: `dquota=6` justo después de `autoboot=0`; `zone show`.
6. Manifiestos guardados a mano (CRC bueno): sin `dquota` se lee; `abc`, `0`,
   `-`, `2000`: 80; clave extra y `dquota` repetida: 73.
7. `zone create` con `dquota=4` (sale en `zone ls`); `dquota=x` y `0`: 80.
8. Segundo arranque: zq vuelve con `dquota=6` (`zone ls`, `zone dquota`,
   `fs stat zona zq bloques=6 cuota=6`, `zone show`); `old` sin cuota.
9. La cuota se sigue aplicando: `b` da -122 de nuevo, `a` intacto, scrub ok.
10. Cuota 8: `b` pasa y se lee; `c` se niega; cuota 0: `c` pasa (10 bloques).
11. `zone save` sin cuota: el archivo es exactamente el formato de antes.

## Commits en `zona-quota-01`

| Commit | Qué |
|---|---|
| `5a6a16a` | 1: kernel (zone.lap, fs.lap, zman.lap, zpersist.lap, shell.lap, trace.lap) |
| `8b6ad20` | 2: `fsw` modo q, `tests/qemu_zquota_test.sh`, Makefile |
| (este) | 3: docs, CHANGELOG, README y RESUMEN |

Autor de todos: Ignacio Peña `<5396413+ipenas-cl@users.noreply.github.com>`.

## Batería

`make all && make qemu-test` (OVMF de Homebrew, UEFI incluido): **373 `ok`, 0 `FAIL`, 0
`SKIP`**, salida 0. Son los 362 de `44cfa71` más los 11 de
`qemu_zquota_test.sh`. Pasan sin cambios las pruebas existentes (zpersist,
zones, fs03, shellpreempt con fsw en modos n y w, cpu, UEFI...). Las únicas
apariciones de «FAIL» están dentro de líneas `ok` (las `uefi: FAIL step=...`
esperadas y la de `-icount`). `qemu_zquota_test.sh` solo: PASS en ~2 min.

## Tamaños

`make all`, Copihue v0.45.34.

| | `44cfa71` | `zona-quota-01` |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 878676 B | 891172 B (+12496), 1741 sectores (tope 8192) |
| `.bss` | 1071225 B | 1071297 B (+72) |
| fin de imagen | `0x5dc0cd` | `0x5df1e5` (tope `0x800000`) |

## Qué queda fuera

- La cuota se aplica solo a la syscall 6 de una zona no global. El shell
  (`fs write`, `fs append`, `zone rm`...) administra y no está sujeto: puede
  dejar una zona sobre su cuota.
- Los snapshots no cuentan para la cuota (cuenta el árbol vivo, como
  `refquota`). Una zona clonada con `base=` cuenta lo que comparte con su base.
- Sin cuota de E/S (operaciones o bytes por segundo), solo de bloques.
- `zone dquota` no guarda solo: hace falta `zone save`.
