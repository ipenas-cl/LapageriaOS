# DTRACE-01: primera etapa de observabilidad estilo DTrace

Rama `dtrace-01`, desde `a718acf` (main, PR 81: planificador apropiativo,
pin de Copihue v0.45.29). Sin push ni PR. Pin de Copihue sin cambios.

## Paso 0: inventario (cómo estaba en `a718acf`)

- **Sondas.** 20 sondas estáticas en `src/kernel/copihue/trace.lap` (OB-01):
  0 sys-enter, 1 sys-exit, 2 switch, 3 pf, 4 pit, 5 pg-alloc, 6 pg-free,
  7 blk-read, 8 blk-write, 9 net-rx, 10 net-tx, 11 irq-kbd, 12 irq-net,
  13 udp-rx, 14 udp-tx, 15 tcp-state, 16 tcp-retx, 17 tcp-rst,
  18 zone-switch, 19 zone-deny. Cada llamador mira `tr_en[id]` (un `i64`) y
  solo si está en 1 llama a `trace_hit(id, pid, a, b)` o a `trace_hit_z`
  (zona explícita). `trace_hit` pone pid y zona en 0 si `sched_on == 0`.
  No había interruptor maestro: cada sonda se prendía sola.
- **sys-enter/sys-exit** (`sys_user`, `usermode.lap`): a = número de syscall,
  b = primer argumento (entrada) o resultado (salida). yield, exit, un exec
  que sale bien y un wait que duerme no dejan salida.
- **switch** (`switch_to`, `sched.lap`): pid y zona = el que sale, a = pid
  que sale, b = pid que entra (la zona que entra no quedaba). Los pasos
  shell ↔ proceso con zonas en segundo plano (`bg_enter`, `bg_leave`) y la
  salida de un proceso a otro (`exit_current`) no dejaban `switch`.
- **Estados de zona** (`zman.lap`): `zone_st[z]` = `ZS_DEFINED` 1,
  `ZS_RUNNING` 2, `ZS_EXITED` 3, `ZS_HALTED` 4, `ZS_CPUSTOP` 5 (0 = sin
  manifiesto). Se asignaban directo en `zm_create`, `zm_start`, `zm_halt`,
  `zm_cpu_charge` (desde el PIT), `zm_last_gone` (`zone_release`, al irse el
  último proceso) y `zm_clear` (destroy). Ninguna sonda los veía.
- **Anillo.** 64 registros de 7 `i64` (`TrEv`: tick, id, pid, zona, a, b,
  tsc) en la `.bss`; `tr_head`, `tr_used` y un solo contador `tr_lost` que
  sumaba dos cosas: registros pisados por desborde y eventos perdidos por
  anidamiento (anillo tomado o pila de flags llena). Escritura y lectura con
  `trace_lock` (irq_save/cli, sin espera).
- **Dónde se filtraba.** Solo **al leer**: la syscall 24 `trace_read(buf, max,
  sel)` con un selector (sonda+1, zona+1, pid+1). Al grabar no había filtro:
  todo evento de una sonda prendida ocupaba lugar.
- **Syscalls.** 23 `trace_ctl` (op 0 set, 1 get, 2 clear, 3 info
  `usados | perdidos << 8`, 4 nprobes, 5 name) y 24 `trace_read`. -22, -14,
  -16.
- **Qué veía una zona.** La máscara de una zona nueva no tiene 23 ni 24
  (`zone_gate` da -1 y `zone-deny` b 1). Con `zone trace` (o `syscalls=23,24`
  en un manifiesto) una zona podía leer con la 24 los eventos **de su propia
  zona** (el kernel forzaba el selector de zona) y usar la 23 op 4 y 5; lo
  demás se negaba con **-1** (`zone_other_denied`), el mismo valor que una
  syscall fuera de la máscara, con `zone-deny` b 4.
- **Shell.** `trace ls|on <sonda>|off <sonda>|dump [n]|count|clear|plant` y
  `traza ...` (programa de anillo 3 `src/user/traza.lap`, 3927 B de código de
  4080).
- **Pruebas.** `tests/qemu_trace_test.sh` (OB-01, con `traza`),
  `tests/qemu_shell_test.sh` (líneas trace), `tests/qemu_zswitch_test.sh`
  (switch/zone-switch con `zone pair`), y además `tests/qemu_iso_test.sh`
  (par.lap lee su propia traza desde una zona, -1 al pedir otra) y
  `tests/qemu_axe2_test.sh` (atk2 'p' usa la 23 op 5 desde la zona k, con
  `zone trace k`, para probar punteros malos).
- **Otros.** `irq_timer` (`idt.lap`) deja `pit` y llama a `bg_tick` o a
  `timer_should_switch`. Códigos de fork -39..-44, exec -50..-58, wait
  -60..-65, zonas 30..67 (y -13, -42), red -99/-101. pid = ranura + 1 para
  `exec` y `zone boot`, `next_pid` (desde 9) para los hijos de fork.

### Línea base (`a718acf`)

`make all` y `make qemu-test` completo en este clon:

| | `a718acf` |
|---|---|
| `stage2.bin` | 2521 B (tope 4096) |
| `kernel.bin` | 744613 B |
| `.bss` | 997753 B |
| fin de imagen | `0x5a961e` (tope `0x800000`) |
| `make qemu-test` | **307 `ok`**, ningún `FAIL`, UEFI incluido |

## Commits

| Commit | Qué |
|---|---|
| `2c8efc3` | paso 0: inventario y línea base |
| `87d854d` | 1: anillo de 1024 con contadores separados |
| `c4d7a13` | 2: sondas (maestro, zone-state, switch) |
| `33a107d` | 3: filtros en el kernel antes de grabar |
| `122169b` | 4: interfaz (`trace stat`/`filter`, 23/24 solo la global, dtz) y pruebas viejas adaptadas |
| `071cc45` | 5: `tests/qemu_dtrace_test.sh` |
| `b7a2b9e` | 5b: la prueba se sincroniza con un `echo` tras el fin de las zonas en segundo plano |
| (este) | 6: docs, CHANGELOG, README y este resumen |

## Qué se hizo, por punto

### 1) Anillo más grande con `dropped` (`trace.lap`)

- `TR_RING` = 1024 registros de 56 bytes en la `.bss` (57344 B; antes 64,
  3584 B). Potencia de 2: el registro número `s` (desde el último clear) va en
  la ranura `s & 1023` (`trace_hit_z`). Sin asignación en el camino de la
  sonda. Por qué 1024: alcanza para una corrida entera de un programa chico
  con entrada y salida de cada syscall (dtz en una zona deja ~80 registros,
  `traza ls` ~800) y para 10,24 s de `pit`; cuesta 56 KiB de la región de
  4 MiB, que queda con más de 2 MiB libres. 4096 serían 224 KiB sin que nada
  lo use, y un dump de 4096 líneas por la serie ya es lento.
- Contadores separados, cada uno con un significado: `tr_total` (grabados,
  `rec`), `tr_dropped` (pisados por desborde: siempre `rec - used`),
  `tr_nested` (perdidos por anidamiento: anillo tomado o pila de flags llena,
  nunca escritos). Van separados porque son hechos distintos; `tr_lost`
  sumaba los dos. El `lost` que siguen imprimiendo `trace count`, `trace ls`,
  `trace dump` y `traza` es ahora `dropped`.
- Escritura y lectura siempre con el anillo tomado (`trace_lock`, cli sin
  espera). `trace_dump` copia de a 32 (`tr_copy`) con el anillo tomado e
  imprime con el anillo libre; si el desborde pisó lo que faltaba imprimir lo
  salta y lo cuenta (`trace dump skipped k`), y si alguien vació el anillo lo
  dice (`tr_gen`). Nunca se ve un registro a medio escribir.
- La 23 op 3 da `usados | (dropped << 16)` (antes `<< 8`: 1024 no cabe en 8
  bits); `traza` lee `>> 16`.

### 2) Sondas (`trace.lap`, `sched.lap`, `zman.lap`, `zone.lap`)

- Costo apagado: el llamador sigue con un solo chequeo, `tr_en[id] != 0`.
  `tr_en` es ahora el indicador efectivo = maestro (`tr_on`) y sonda elegida
  (`tr_want`), recalculado por `tr_recompute` en cada cambio; no se agregó
  ningún chequeo al camino caliente.
- `sys-enter`/`sys-exit` (`sys_user`): ya tenían tick, zona, pid, número y
  rax; se comprobó en QEMU que con un programa en una zona el pid y la zona son
  los del proceso (dtz en la zona 1: todo con `pid 1 ... z 1`, getpid devuelve
  1, las 23/24 devuelven -70, exit lleva 42).
- `switch`: `a` y `b` son ahora el pid y la zona del que entra (antes los dos
  pid); el pid y la zona del registro son los del que sale. Además de
  `switch_to` (cesión, PIT, cuota), quedan los pasos shell ↔ proceso con
  zonas en segundo plano (`bg_enter`; `bg_leave(fp, fz)`, que recibe el pid y
  la zona del que sale porque, si sale por exit, `release_proc` ya puso su
  zona en 0; `bg_shell` igual, y sus llamadores en `fork.lap`, `udp.lap`,
  `tcp.lap`). El shell es pid 0, zona 0.
- Sonda nueva 20 `zone-state` (`zm_set_st`, `trace_zone_st`): todo cambio de
  `zone_st` pasa por ahí. create (0→1), boot (→2), halt (2→4), cpu-stopped
  (2→5, pid 0: lo decide el PIT), exited (2→3, pid del último proceso:
  `zone_release(z, pid)` y `zm_last_gone(z, pid)`), destroy (→0).
- No se agregaron sondas de red con zona (opcional): no quedaba limpio sin
  tocar más código de red.
- No se escribe en xmm con asm propio: no se agregó asm.

### 3) Filtros en el kernel antes de grabar (`trace.lap`)

- `tr_pass` en `trace_hit_z`, con el anillo tomado y antes de escribir: zona,
  pid y máscara de sondas. Lo que no pasa suma `tr_filtered` (su propio
  contador, `filtered`) y no ocupa lugar.
- Cada filtro tiene su bandera (`tr_fz_on`, `tr_fp_on`, `tr_fe_on`): "sin
  filtro" es la bandera en 0, nunca un valor. `zone 0` y `pid 0` son filtros
  válidos (la global y el shell) y se ven distintos de `zone=-`/`pid=-`.
- `tr_filter_set` valida (zona 0..7 creada, pid ≥ 0, máscara no vacía de
  sondas existentes) y cambia con el anillo tomado.

### 4) Interfaz (`trace.lap`, `zone.lap`, `zman.lap`)

- Shell: `trace on`/`trace off` sin sonda (maestro), `trace on|off <sonda>`,
  `trace clear`, `trace filter [off|zone <n>|pid <n>|ev <s,s,...>]`, `trace
  stat` (una línea: `trace stat on rec=.. dropped=.. nested=.. filtered=..
  used=../1024 zone=.. pid=.. ev=..`), `trace dump [n]` (el formato de línea
  de OB-01, con tick, sonda, pid, a = número de syscall, b = argumento o rax,
  zona y tsc), `ls`, `count`, `plant`. Errores `trace fail <código>
  <nombre>`.
- Syscalls 23/24 solo la global: `zone_gate` niega las dos a toda otra zona
  con `TRACE_E_DENIED` (-70) antes de mirar la máscara, deja `zone-deny` con
  `b` = 5 y suma `niega`. -70 no coincide con -22, -14, -16, -1 (máscara), los
  inexistentes del trazador (-71 `TRACE_E_NOZONE`, -72 `TRACE_E_NOPROBE`) ni
  ningún código de zonas, fork, exec, wait o red. En ese camino el `-1` de
  OB-01 significaba lo mismo que una syscall fuera de la máscara: ya no se usa
  para el trazador.
- **Cambio de semántica de OB-01**: una zona ya no lee ni sus propios eventos
  (antes, con `zone trace`, leía los suyos y la 23 op 4 y 5). `zone trace` se
  quitó y un manifiesto no puede pedir 23 ni 24 (`zm_sys_allowed`: `zone fail
  49`). Dicho en docs/trace.md, docs/zonas.md y CHANGELOG.
- 23: ops nuevas 6 (maestro), 7 (filtro), 8 (campo del estado); sonda
  inexistente -72. 24: `max` 1..32, `sel` sin bits sobre el 39, sonda y zona
  del selector existentes; el puntero se valida con `uptr_range_ok` antes de
  copiar, y solo se copian registros del anillo.
- Programas: `traza` sigue en 3927 B de código (tope 4080): no maneja maestro,
  filtro ni estado, eso es del shell (y de la 23). `dtz` es un AXE2 nuevo
  (`src/user/dtz.lap`, `trace plant`).

### 5) Prueba (`tests/qemu_dtrace_test.sh`, `make qemu-dtrace-test`, en `make qemu-test`)

| Qué | Sección |
|---|---|
| estado inicial, sin filtro distinto de zona 0/pid 0, 21 sondas | (a) |
| trace on, programa (dtz) en una zona en segundo plano, trace off, dump: syscalls con pid, zona y retornos reales (getpid = pid, 23/24 = -70, exit 42; los caracteres de la syscall 1 forman la salida de dtz), switch shell ↔ dtz, zone-state create/boot/exited | (b) |
| la zona llamó a 23 y 24 (apagar maestro, prender todo, quitar filtro, vaciar, leer): -70, búfer intacto, estado igual (`trace stat` y sondas elegidas) | (b) |
| switch entre procesos con pares (pid, zona) correctos; zone-state cpu-stopped, halt, destroy | (c) |
| filtro por zona, por tipo, por pid (1 y 0): nada de otro, más de cero de lo pedido, `filtered` > 0 | (d1), (d2), (d3) |
| desborde: `dropped = rec - 1024`, `used=1024/1024`, `nested=0`, 1024 líneas bien formadas, sondas válidas, tick y tsc que no bajan; `dump 5` | (e) |
| bordes: sonda, zona, comando inexistentes; pid negativo; listas mal formadas; dump 0/-4/x/enorme; syscalls (dtz g): punteros malos, max fuera de rango, selector malo, op y campos malos, estado intacto; `traza ptr`; `traza zone` -70 | (f) |
| `regs` | sigue en `tests/qemu_fork_test.sh` dentro de `make qemu-test` |

Pruebas viejas adaptadas (en el commit 4, con la razón en cada una):
`qemu_iso_test.sh` y `par.lap` (todo -70; 24 zone-deny en vez de 14, 1 en la
misma zona en vez de 0), `zona.lap` (el barrido de syscalls espera -70 en 23 y
24), `qemu_axe2_test.sh` (el ataque de punteros con la 23 op 5 corre en la
global: en una zona ahora da -70 antes de mirar el puntero),
`qemu_trace_test.sh` (21 sondas, `traza zone` da -70 y b 5) y
`qemu_shell_test.sh` (el lazo de desborde con `pit` espera hasta 60 vueltas:
1024 registros tardan 10,24 s).

**Contra la base.** `tests/qemu_dtrace_test.sh` corrido contra `a718acf`
(worktree `../dtrace-base`, compilado con el mismo compilador) da **84 FAIL**
y termina en 1; fallan todas las secciones (a)–(f). Las primeras:

```
FAIL: 'trace stat' debía dar 'trace stat on rec=0 dropped=0 nested=0 filtered=0 used=0/1024 zone=- pid=- ev=-': trace bad cmd|
FAIL: 'trace filter' debía dar 'trace filter zone=- pid=- ev=-': trace bad cmd|
FAIL: trace ls sin '20 zone-state off 0': 18 zone-switch off 0|19 zone-deny off 0|trace lost 0|
FAIL: 'trace off' debía dar 'trace off': trace bad probe|
FAIL: dz no terminó: ...|zone boot dz bg|zone fail 51 programa-inexistente|
FAIL: (c) anillo: switch: el que entra (pid 2, zona 1) no es un par válido: t 5055 switch pid 2 a 2 b 1 z 3 c 50669301000|...
FAIL: desborde: el dump trajo 64 líneas, esperaba 1024
FAIL: 'trace dump 0' debía dar 'trace fail -22 argumento': trace begin|t 13433 sys-exit pid 1 ...
FAIL: traza zone 1: run begin|traza zone 0 deny -1||exit pid=1 freed=7||run end|exec ok|
FAIL: traza zone 1: falta zone-deny a 23 b 5 en la zona 1
FAIL: qemu_dtrace_test: 84 fallas
```

Después (este árbol): las 9 líneas `ok` de la prueba, ninguna FAIL.

Una intermitencia de la prueba, no del kernel: en la primera `make
qemu-test` completa la sección (c) leyó un `trace dump` vacío. Al terminar
las zonas en segundo plano, la primera tecla hace que el shell imprima `zone
bg fin ...` y vuelva a mostrar el prompt, y ese prompt de más adelantaba a
`typewait`. El commit 5b agrega `sync_shell` (`echo syncN` y esperar esa
línea) tras cada fin de zona en segundo plano; después, tres corridas
seguidas de la prueba y la batería completa en verde.

## Qué NO se hizo

- Predicados y acciones tipo D, agregaciones, sondas dinámicas, varios
  consumidores, lectura delegada a una zona (una vista propia acotada sería un
  permiso aparte; hoy la zona no ve nada).
- Sondas de red con zona (opcional): no.
- `switch` en la salida de un proceso que le pasa la CPU a otro
  (`exit_current`) y en el comienzo/fin de una corrida en primer plano
  (`sched_go`): no dejan `switch` (como en OB-01); la salida se ve con
  `sys-enter` 5, `zone-switch` y `zone-state`. Agregarlo cambiaba las
  cuentas de `qemu_zswitch_test.sh` y `qemu_shell_test.sh`.
- `traza` no maneja maestro, filtro ni estado (no hay lugar en el AXE1).
- No se volvió a medir el costo de una sonda apagada (el chequeo no cambió).
- Ninguna syscall nueva: se extendieron la 23 y la 24.

## Tamaños

| | `a718acf` | DTRACE-01 |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 744613 B | 777743 B |
| `.bss` | 997753 B | 1049905 B |
| fin de imagen | `0x5a961e` | `0x5be340` (tope `0x800000`) |
| `traza` (AXE1, código) | 3927 B | 3927 B (tope 4080) |
| `par` (AXE1, código) | 3911 B | 3629 B |
| `zona`/ztest (AXE1, código) | 3680 B | 3759 B |
| `dtz` (AXE2) | — | 4144 B (texto 4096, 2 páginas) |

## Batería

`make qemu-test` completo, UEFI incluido: FINAL_OK `ok`, FINAL_FAIL.

## Pedidos a Copihue

Ninguno: no hizo falta nada que el compilador fijado (v0.45.29) no tuviera.
Se encontró, sin que sea del compilador, que `sin` es una función de `awk`
(la prueba usaba esa variable).
