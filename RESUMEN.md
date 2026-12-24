# FS-03: `fs diff`, `fs snap del` y `fs stat` de uso

Rama `fs-03`, empezada desde `1c51d93` (main, PR 85: DTRACE-02). Sin push ni
PR. Pin de Copihue sin cambios (`COPIHUE_COMMIT ?= v0.45.34`). Sin Python:
kernel en Copihue, pruebas en bash. Sin cambios en el formato del disco (v2,
`AFS1`, `AINO`, tabla de 8 snapshots). Detalle en `docs/fs.md` («Diff» y
«Uso»).

## Qué hay

- **`fs diff <A> [B]`** (estilo `zfs diff`). `A` y `B` son snapshots o
  `live`; sin `B`, contra el vivo. Líneas `+ <ruta>`, `- <ruta>`, `M <ruta>`
  (archivo con otro inodo o tamaño), `T <ruta>` (archivo <-> directorio);
  `(sin cambios)` si no hay ninguna; al final `fs diff ok cambios=N`. Un
  directorio agregado o borrado sale con todo lo de adentro; uno que está en
  los dos no sale como `M` (salen sus hijos); `T` no baja.
  - Sin memoria dinámica: pila de 32 niveles y dos tablas de directorio de
    2 KiB en `.bss` (las del nivel de arriba; al volver se recargan las del
    padre). Dos directorios con el mismo inodo no se bajan (copy-on-write).
  - Códigos (regla `sshhole`, uno por causa): 11 argumentos (falta A, un
    tercero, nombre de más de 11 bytes), 16 sin snapshot A, 17 sin snapshot
    B, 18 más de 32 niveles, y los de leer: 1..5 (disco, 5 CRC), 8
    (estructura mala o un ciclo de directorios), 12 (v1).
  - `fs diff` entra en `bg_cmd_ok` (solo lee, bajo `LK_FS` de `cmd_locks`).
- **`fs snap del <nombre>`**: el mismo `fs_snap_remove` que `fs snap rm`
  (intacto): saca la entrada del superbloque y `fs_gc` recalcula el bitmap con
  lo alcanzable desde el vivo y los snapshots que quedan. 11 sin nombre o con
  algo más; 7 si no existe. `del` y `live` quedan reservados como `rm`.
- **`fs stat`** sin ruta:

  ```
  fs stat total=T usados=U libres=L snaps=S
  fs stat vivo=V solo_snaps=X sistema=Y huerfanos=H
  fs stat zona <nombre> bloques=N
  ```

  `usados + libres = total` y `usados = sistema + vivo + solo_snaps +
  huerfanos` siempre; `fs scrub ok bloques=` es `2 + vivo + solo_snaps`. 8 si
  el barrido encuentra algo roto o un bloque alcanzable marcado libre.
  `fs stat <ruta>` no cambia.

## `tests/qemu_fs03_test.sh`

`make qemu-fs03-test`, también en `make qemu-test`. **10 `ok`, 0 FAIL.**

- diff sin cambios (snap1/vivo/live/consigo mismo);
- `snap1` → cambios → `snap2`: 12 líneas exactas (`-` archivo y directorio
  con hijo, `M` con el mismo tamaño, `+` de un directorio anidado, `T` en los
  dos sentidos); al revés invierte `+` y `-`;
- cambios en el vivo: `M /keep`, `M /same/s` (mismo texto reescrito), `- /d/b`;
- códigos 11, 16, 17; `live` y `del` reservados;
- `fs snap del snap1`: libres +17 y solo_snaps -17 (contado a mano), vivo
  igual, snap2 y el vivo se leen intactos, scrub ok antes y después;
- tres zonas (z1 46, z2 8, z3 1 bloques, a mano); con un snapshot, borrar un
  archivo de 20 KiB de z1 pasa 48 bloques a `solo_snaps` y `fs snap del` los
  libera;
- un inodo de directorio pisado desde afuera: `fs diff` da 5; un bloque en uso
  marcado libre: `fs stat` da 8.

Cada `fs stat` de la prueba cuadra con el bitmap y con `fs scrub`.
`tests/qemu_shellpreempt_test.sh` (e4) suma: con una zona en segundo plano,
`fs diff` y `fs stat` corren y `fs snap del` da `shell busy`.

## Commits en `fs-03`

| Commit | Qué |
|---|---|
| `7fc9973` | 1: `fs diff`, `fs snap del`, `fs stat` de uso (fs.lap, shell.lap) |
| `a0a2f5b` | 2: `tests/qemu_fs03_test.sh`, Makefile, (e4) de `qemu_shellpreempt_test.sh` |
| (este) | 3: docs, CHANGELOG, README y RESUMEN |

Autor de todos: Ignacio Peña `<5396413+ipenas-cl@users.noreply.github.com>`.

## Batería

Limpieza equivalente a `make clean` (build/ y los `*_img.lap` generados) salvo
`build/copihue` (ya en v0.45.34, para no volver a clonar), después `make all
&& make qemu-test` (OVMF `/opt/homebrew/share/qemu/edk2-x86_64-code.fd`, UEFI
incluido): **349 `ok`, 0 `FAIL`, 0 `SKIP`**, salida 0. Son los 339 de
DTRACE-02 más los 10 de `qemu_fs03_test.sh` (la (e4) de
`qemu_shellpreempt_test.sh` ganó comprobaciones, no líneas `ok`). Pasan
`qemu_fs2_test.sh` y `qemu_fs3_test.sh` sin cambios, `qemu_uefi_test.sh`,
`qemu_uefi_blk_test.sh`, `qemu_bigkernel_test.sh` y los dos `qemu_cpu_test.sh`.
Las únicas apariciones de «FAIL» están dentro de líneas `ok` (la de `-icount`
«sin FAIL» y las tres `uefi: FAIL step=...` esperadas).

## Tamaños

`make all`, Copihue v0.45.34.

| | `1c51d93` | `fs-03` |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 844701 B | 853080 B (+8379), 1667 sectores (tope 8192) |
| `.bss` | 1062681 B | 1069073 B (+6392) |
| fin de imagen | `0x5d1ab6` | `0x5d5469` (tope `0x800000`) |

## Qué queda fuera

- `M` es por inodo o tamaño, no por contenido.
- `T` no lista lo de adentro del directorio que aparece o desaparece.
- `fs stat` por zona cuenta lo compartido entre zonas (clones) en cada una.
