# DTRACE-02: agregaciones en vivo y diagnóstico de la entrada perdida (`vesion`)

Rama `dtrace-02`, empezada desde `41128de` (main, PR 84: DTRACE-01). Sin push
ni PR. Pin de Copihue sin cambios (`COPIHUE_COMMIT ?= v0.45.34`). Sin Python:
kernel y programas en Copihue, pruebas en bash/awk.

## Parte 1: `vesion` en vez de `version`

`verify-full-qemu-2.log`: `FAIL 'version' -> 'Copihue'`; el shell recibió
`vesion` y respondió `unknown command: vesion`.

**Por dónde llega la entrada.** Por el teclado PS/2: `tests/qemu_shell_test.sh`
teclea cada carácter con un `sendkey` del monitor de QEMU (IRQ1 → `irq_kbd` →
`kbd_on_scancode` → cola de 128 → `kbd_getc` → `read_line`). COM1 es solo
salida (`-serial file:`); el kernel no lee el RX de COM1 (`console.lap` solo
tiene `serial_init` y `serial_putc`), así que un búfer circular RX no
arreglaba nada.

**Dónde se perdió la `r`: en el anfitrión, antes de QEMU.**

- La corrida mala tiene `kbd_irqs 161`; en los logs de `lapageriaos-work/`,
  todas las corridas buenas de esta versión del script dan **163** (las de
  versiones más viejas, con menos teclas, 151). Faltan exactamente
  2 IRQ1: el make y el break de una tecla. El guest nunca recibió una
  interrupción de la `r`: no la perdió la cola ni `read_line`.
- En la línea 26 del log, justo entre el `ok` de `kB!` y los casos del shell:
  `socat[48553] E connect(... mon.sock): Connection refused`. Es el único error
  y cae en los casos tecleados.
- `mon()` (copiado en 23 pruebas) era `echo "$1" | socat - UNIX-CONNECT:"$MON"
  >/dev/null`: un socat nuevo por tecla y el error ignorado. El monitor de QEMU
  (`-monitor unix:...,server,nowait`) atiende a un cliente por vez; con la
  máquina cargada (otras QEMU corriendo a la vez), el socat siguiente puede
  llegar antes de que QEMU cierre el anterior y el `connect()` se rechaza. El
  `sendkey r` no se entregó.
- Reproducido: dos emisores con el `mon()` viejo contra un monitor, 300
  conexiones, **35 rechazadas** (20/150 y 15/150) con el mismo mensaje `E
  connect(...): Connection refused`.

La cola del teclado se revisó igual: es de un productor (IRQ1) y un consumidor
(el shell), con índices `volatile`, sin carrera. La única pérdida posible era
la cola llena, y era silenciosa.

**Arreglos.**

1. `tests/qemu_mon.sh` (commit 1): un `mon()` compartido por las 23 pruebas.
   Reintenta solo si el socat falló en el `connect()` (QEMU no leyó nada: el
   reintento no duplica la tecla); cualquier otro error, o 100 intentos, es
   FAIL de la prueba. Ninguna tecla se pierde en silencio. `MON_RETRIES` cuenta
   los reintentos.
2. Kernel (commit 2): `kbd_push` con la cola llena suma `kbd_lost` (antes tiraba
   la tecla sin rastro) y `kbd_chars` cuenta las que entraron; `irqs` imprime
   `kbd_irqs`, `kbd_chars` y `kbd_lost`.
3. Prueba de ráfaga en `tests/qemu_dtrace2_test.sh` (r1..r4): seis comandos en
   bloques de 8 teclas por una sola conexión al monitor; tecleo anticipado
   durante `spin 400` con las sondas `pit` e `irq-kbd` prendidas (carga de
   interrupciones); contabilidad exacta (343 caracteres tecleados = `kbd_chars`
   +343, `kbd_lost` +0, `kbd_irqs` +686); y un desborde a propósito (140 teclas
   con el shell en `spin`: 127 entran, `kbd_lost` +13).

Las teclas van en bloques de 8 con pausa porque la cola de entrada de QEMU es
corta: un bloque de cientos de teclas se perdería dentro de QEMU, antes del
guest, y eso no prueba nada del kernel.

## Parte 2: DTRACE-02, agregaciones en vivo

`src/kernel/copihue/trace.lap` (commit 3). Detalle en `docs/trace.md`, sección
«Agregaciones en vivo».

- Tablas fijas en la `.bss`, escritas en `trace_hit_z` con el mismo
  `trace_lock` (irq_save, sin espera), solo con eventos grabados (sonda elegida,
  maestro prendido, filtro pasado): `agg_probe[21]`, `agg_zone[8]`,
  `agg_pz[21*8]`, `agg_sysz[65*8]` (`sys-enter` por syscall y zona; la fila 64
  junta las demás) y `agg_zbad`. En total unos 6 KiB.
- Histograma log2 de 24 cubos del delta de `rdtsc` entre `sys-enter` y
  `sys-exit`, por ranura de proceso: bandera `agg_pv[ranura]` explícita
  (nunca `tsc == 0` como «no hay»), y el par exige mismo pid, mismo nr y la
  misma generación (sube al cambiar sondas, maestro o filtro y en `agg clear`).
  Sin pareja suma `unmatched`; `min`/`max` solo valen con `n > 0`; un delta
  negativo iría a `neg`.
- Shell: `trace agg`, `trace agg hist`, `trace agg clear`. `trace clear` vacía
  solo el anillo; `trace agg clear` solo las agregaciones.
- Syscall 23 (solo la zona global, -70 para las demás): op 9 lee una celda
  (clase 0 sonda, 1 zona, 2 sonda/zona, 3 syscall/zona, 4 cubo, 5 resumen) y
  op 10 vacía. Códigos distintos: -22 argumento, -72 sonda inexistente, -71
  zona inexistente, -73 `TRACE_E_EMPTY` (min/max sin datos), -16 ocupado.
- `src/user/dag.lap` (AXE2, `trace plant`): desde una zona las siete ops de
  agregación dan -70; desde la global, bordes, su foto (= `trace agg`) y op 10.
- `src/user/traza.lap` (commit 5): `traza ptr` probaba que la op 9 era
  desconocida (-22); ahora usa la 11. `qemu_trace_test.sh` falló con `ptr bad`
  en la primera corrida completa por esto.

Copihue v0.45.34 compiló todo sin cambios ni pedidos nuevos.

## Commits en `dtrace-02`

| Commit | Qué |
|---|---|
| `275b2f6` | 1: arnés: `mon()` compartido que no pierde teclas (causa de `vesion`) |
| `9088454` | 2: teclado: `kbd_chars` y `kbd_lost` |
| `e67c040` | 3: agregaciones en vivo, `trace agg`/`hist`/`clear`, syscall 23 ops 9 y 10, `dag` |
| `cd2b7c5` | 4: `tests/qemu_dtrace2_test.sh` (`make qemu-dtrace2-test`, en `make qemu-test`) |
| `dfe99b1` | 5: `traza ptr`: la op desconocida pasa de la 9 a la 11 |
| (este) | 6: docs, CHANGELOG, README y RESUMEN; resultados de la prueba |

Autor de todos: Ignacio Peña `<5396413+ipenas-cl@users.noreply.github.com>`.

## `tests/qemu_dtrace2_test.sh`

**Contra la base `41128de`** (`../dtrace02-base`, compilada con el mismo
Copihue v0.45.34): **FALLA**, `FAIL: qemu_dtrace2_test: 55 fallas`, salida 1
(`docs/dtrace2-vs-base-41128de.log`). `trace agg` es `trace bad cmd`, `irqs` no
tiene `kbd_chars`/`kbd_lost`, `trace plant` no escribe `dag` (`zone fail 51
programa-inexistente`). En la base las líneas de la ráfaga (r2) sí llegan
enteras: el kernel no perdía teclas; falla la contabilidad, que no existía.

**En `dtrace-02`**: **PASA**, 14 `ok` y 0 FAIL
(`docs/dtrace2-vs-dtrace-02.log`, dentro de `make qemu-test`):

- (a) agregaciones vacías al arrancar, los 24 cubos con sus rangos;
- (r1)–(r4) ráfaga y tecleo anticipado: 0 caracteres perdidos; desborde
  contado (13);
- (b) `dag` en la zona 1: `trace agg` = el anillo celda por celda (82 eventos)
  y `trace agg hist` = el histograma que sale de emparejar el dump, cubo por
  cubo (n=34, unmatched=0); ops 9 y 10 desde la zona dan -70 con su
  `zone-deny`, y las agregaciones no se vaciaron;
- (c) `trace clear` deja las agregaciones; `trace agg clear` deja el anillo;
- (d) maestro apagado no mueve nada; filtros de zona, pid y sonda (con `ev
  sys-exit`: hist vacío y unmatched = 34);
- (e) `exec dag` en la global: bordes -22/-71/-72/-73, foto `[81 81 34 34]` =
  `trace agg`, op 10 vacía y deja el anillo;
- (f) bordes del comando.

## Batería

`make clean && make qemu-test` completo en este árbol (Copihue v0.45.34, OVMF
`/opt/homebrew/share/qemu/edk2-x86_64-code.fd`, UEFI incluido): **339 `ok`, 0
`FAIL`, 0 `SKIP`**, salida 0. Cuadra con los 325 que el RESUMEN de DTRACE-01
da para su batería (no se volvió a correr la batería completa sobre
`41128de`) más los 14 de `qemu_dtrace2_test.sh`. Pasan `qemu_uefi_test.sh`, `qemu_uefi_blk_test.sh`,
`qemu_bigkernel_test.sh` y los dos `qemu_cpu_test.sh`. Las únicas apariciones de
«FAIL» en la salida están dentro de líneas `ok` (la de `-icount` «sin FAIL» y
las tres `uefi: FAIL step=...` que la prueba de UEFI espera a propósito).

## Tamaños

`make clean && make all`, Copihue v0.45.34.

| | `41128de` | `dtrace-02` |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 811573 B | 844701 B (+33128), 1650 sectores (tope 8192) |
| `.bss` | 1050673 B | 1062681 B (+12008) |
| fin de imagen | `0x5c6a66` | `0x5d1ab6` (tope `0x800000`) |
| `traza` (AXE1, código) | 3927 B | 3927 B (tope 4080) |
| `dag` (AXE2) | — | 4144 B (texto 4096, imagen 4112, memoria 4112, 2 páginas, 967 escrituras) |

## Qué queda fuera

- Histograma por zona o por syscall, agregaciones por pid y claves arbitrarias
  al estilo D.
- Las agregaciones no tienen lectura delegada a una zona (todo -70).
- La cola del teclado sigue en 128; un desborde ahora se cuenta, no se evita.
