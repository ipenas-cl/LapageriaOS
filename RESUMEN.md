# SHELL-PREEMPT: el shell se puede interrumpir por el PIT en comandos normales

Rama `shell-interrumpible`, desde `a718acf` (main, PR 81: planificador
apropiativo parcial, pin de Copihue v0.45.29, sin cambiarlo). Sin push ni PR.
`make qemu-test` completo en verde: **316 `ok`**, 0 FAIL, salida 0, UEFI
incluido (307 de la base + las 9 secciones de la prueba nueva).

| Commit | Qué |
|---|---|
| `60efb0a` | 0: inventario y línea base (este archivo) |
| `841e62b` | 1: candados (`lock.lap`) y sus enganches; el shell todavía solo en sus ventanas |
| `61696fd` | 2: el PIT saca al shell en cualquier comando; traspaso; `rep`, `disk rd`, más comandos con zonas en bg |
| `9cab352` | 3: `qemu_bigkernel_test.sh` con relaciones exactas |
| `bbe9bd2` | 4: `tests/qemu_shellpreempt_test.sh`, `fsw`, `falla` |
| (este) | 5: docs, CHANGELOG, README y este resumen |

## Resultado en una línea

Con zonas en segundo plano el shell se interrumpe en cualquier punto con
IF = 1: httpd contesta y dos zonas escriben el fs mientras el shell corre
`fs bigr/ls/cat/write`, `zone list`, `ps` y `disk rd` en bucle. Lo compartido
lo protegen tres candados con dueño (fs, zonas/procesos, línea de consola) y
secciones cortas con IF = 0 (red, PMM, `putc`, armar/retirar procesos).

## Paso 0: inventario y línea base (cómo está en `a718acf`)

### Quién corre en anillo 0 y con qué IF

- **El shell** (`shell_run`, código de anillo 0, no es un proceso) corre con
  IF = 1. Con zonas en segundo plano (`bg_on`) `bg_tick` (`sched.lap`, desde
  `irq_timer`) solo lo saca dentro de una ventana (`shell_pre = 1`): la espera
  de una tecla (`bg_wait`, desde `kbd_getc`) y `spin`. Fuera de una ventana el
  PIT vuelve con `return 0` y los procesos esperan: es un candado grande. Por
  eso con `bg_on` solo se permiten comandos cortos (`bg_cmd_ok`).
- **Una syscall** corre entera con IF = 0 (SFMASK 0x200, `program_syscall`).
  Las que esperan (`udp_park`, `tcp_park`, `wait_park`) dejan un marco que
  vuelve a ejecutar el `syscall` y ceden la CPU; nunca quedan a medias. Las
  esperas con `sti; hlt` dentro de una syscall (`udp_recv`, `tcp_sleep`) solo
  pasan en primer plano.
- **Las IRQ** (PIT `irq_timer`, teclado `irq_kbd`, e1000 `irq_net`) corren con
  IF = 0. El PIT hace `tcp_tick` siempre y, con `bg_on`, `bg_tick`:
  `udp_tick`, `zcpu_tick` (que puede marcar `cputot` con `zm_cpu_charge`),
  `zm_cpu_reap` (retira procesos: imprime, libera páginas, sockets y cupos) y
  el cambio de contexto. La e1000 vacía el anillo (`net_rx_drain`): sockets,
  respuestas TCP/ARP y despertar procesos (4 -> 1).

### Estado global compartido

| Estado | Archivo | Lo escribe (contexto) | Si el PIT corta al shell a mitad (hoy no puede) |
|---|---|---|---|
| fs: `fs_super`, `fs_ib`, `fs_dt`, `fs_bl`, `fs_stk`, `mg_*`, bitmap e inodos en disco, `fs_buf`, `fs_big` | `fs.lap` | shell (`fs ...`, `zone create/boot`, `exec`, `*plant`); syscalls 6, 7 (archivos de zona), 30 (exec), 32 (zone_ctl boot) | una syscall 6/7 ve un directorio o un bitmap a medio escribir: fs corrupto |
| bloque: `blk_data/meta/raw`, `blk_dev`, puertos y estado ATA/AHCI | `blk.lap`, `ata.lap`, `ahci.lap` | los mismos, a través del fs; `disk`, `blk`, `ahci` | un comando ATA a medias (cada sector ya va con `irq_save` en `ata.lap`) o el búfer pisado |
| carga de programas: `exec_buf`, `exec_code`, `ex_*` (ranura 0) | `exec.lap` | shell (`zone boot`, `exec`), syscalls 30 y 32 | `zone boot` arma la imagen que cargó otra syscall |
| nombres: `fs_name`, `fs_name2`, `fs_path`, `fs_path2` | `fs.lap`/`shell.lap` | el shell al leer argumentos; `zm_load_prog` (syscall 32) | el shell abre otro nombre |
| `fs_sub`, `line`, `line_len`, `parse_pos` | `shell.lap` | solo el shell | — |
| tabla de zonas: `zone_live/cap/pages/hi/mask/nproc/maxproc/niega/fuga/name/st/prog/mcpu/cputot/kpend/ip/bg` | `zone.lap`, `zman.lap` | shell (`zone create/boot/halt/cpu/destroy`); syscalls 5 (zone_release), 8, 9, 25–27, 29–32; PIT (`zm_cpu_charge`, `zm_cpu_reap`) | una zona a medio crear que arranca la syscall 32; cupos y estados a medias |
| `zone_raw`, `zone_path`, `zone_io` | `zone.lap` | syscalls 6, 7, 27, 30, 32; shell (`zone ls`, `zone create`) | el shell imprime o crea otra ruta |
| tabla de procesos: `proc_state/pid/ksp/pml4/rsp0/sys/pages/npages/zone/ppid/xcode/lbuf/io/ihi/wlo/stk/uva/held` | `sched.lap`, `fork.lap` | shell (`zone boot/halt`, `ps`); syscalls 4, 5, 26, 29–32; PIT (cambio, `udp_tick` 4 -> 1, retiro); e1000 (4 -> 1) | el PIT elige una ranura a medio armar o a medio liberar (tablas devueltas al PMM): cuelgue; `fork` toma la ranura que eligió `zone boot` |
| planificador: `cur_i`, `saved_ksp`, `saved_cs`, `sched_on`, `q_used`, `shell_ksp`, `shell_cr3`, `idle_on`, `bg_on` | `sched.lap` | PIT, syscalls que ceden, `bg_*` | — (siempre con IF = 0) |
| `zcpu_q/use/tot/...` | `sched.lap` | PIT; shell (`zcpu_reset` en create/destroy, `zone cpu`) | contadores de una palabra |
| `charge_zone`, `build_zone`, `zone_errno` | `pmm.lap`, `zone.lap` | shell al armar (dentro de `irq_save`); syscalls 8, 29, 30, 32; `release_proc` | se le cobra a otra zona |
| PMM: `pmm_bitmap`, `pmm_given`, `pmm_free`, `pmm_last_err` | `pmm.lap` | shell (armado), syscalls 8/29/30/32/5, PIT (retiro), #PF de demanda | un marco entregado dos veces (`alloc_from` y `free_page` no apagan IF) |
| consola: `con_row/col/attr/nout`, VGA, COM1 | `console.lap` | shell; syscalls 1, 2, 3, 5, 14, 26, 27, 30, 32; PIT (retiro); excepciones de anillo 3 | cursor a medias; líneas mezcladas a mitad de palabra |
| `uline`, `uline_n` | `usermode.lap` | syscall 1; `uline_flush` en exit, fallo y retiro | por ranura |
| red: anillos y búfer de envío e1000, `net_*`, `udp_*` (sockets, colas), `tc_*` (TCP) | `net.lap`, `udp.lap`, `tcp.lap` | syscalls 12–22; IRQ e1000; PIT (`tcp_tick`, `udp_tick`); shell (`net/udp/tcp stat` lee, con `irq_save` para el chip; lo demás solo sin `bg_on`) | ya está todo con IF = 0: syscalls e IRQ, y el shell con `net_*_locked`/`irq_save` |
| teclado: `kbd_buf/head/tail` | `keyboard.lap` | IRQ1 produce, el shell consume | un productor y un consumidor |
| trazas: `tr_*` | `trace.lap` | IRQ, syscalls; shell (`trace`, solo sin `bg_on`) | `trace_hit` ya usa `irq_save` |

### Copihue (v0.45.29, `build/copihue/docs/REFERENCE.md`)

- `irq_save()`/`irq_restore(f)`, `cli()`/`sti()`, `hlt()`, `pause()`.
- Atómicos sobre `*volatile u32/u64`: `atomic_load_acquire/seq_cst`,
  `atomic_store_release/seq_cst`, `fetch_add`, `atomic_add`, `swap` (`xchg`),
  `compare_exchange` (`lock cmpxchg`), `fence`, `cpu_pause`. `let volatile`
  solo en escalares (no en arreglos).
- `interrupt fn` recibe el puntero al marco de la CPU; los 15 GPR quedan 120
  bytes debajo; reapuntar `frame` es el cambio de contexto del PIT.
- `syscall fn`: el cuerpo no toca `rbp` ni `r12`..`r15`; el epílogo pone en 0
  `rbx`, `rsi`, `rdi`, `r8`, `r9`, `r10` (y `rdx` salvo dos valores).
- `save_context`/`restore_context` (Ctx de 8 qwords: rip, rsp, rbp, rbx,
  r12..r15) sin nombrar registros.
- Una sola CPU: alcanza con IF = 0 para las secciones cortas; no hace falta
  pedir nada a Copihue.

### Línea base (`a718acf`, pin v0.45.29)

`make all` y `make qemu-test` completo: **307 `ok`**, 0 FAIL, salida 0, con
las pruebas UEFI corridas (`qemu-uefi-test`, `qemu-uefi-blk-test`, la parte
UEFI de `qemu_bigkernel_test`).

| | `a718acf` |
|---|---|
| `stage2.bin` (tope 4096) | 2521 B |
| `kernel.bin` | 744613 B |
| `.bss` | 997753 B |
| fin de imagen (tope `0x800000`) | `0x5a961e` |

## 1. Candados (`841e62b`; traspaso en `61696fd`)

Mecanismo (`src/kernel/copihue/lock.lap`, documentado en el archivo y en
`docs/zonas.md` «Candados y shell apropiable»). Idea central: una syscall
corre entera con IF = 0, así que **solo el shell puede tener un candado a
través de un cambio de contexto**.

- **Tres candados que duermen**, con dueño `lk_owner` = 0 libre, 1 shell, 2 + i
  ranura i (0 solo significa libre): `LK_FS` (fs, disco, `exec_buf`, nombres de
  carga), `LK_ZONE` (tablas de zonas y procesos, `zone_raw/path/io`), `LK_CON`
  (la línea de la consola, por `putc`: `lk_con_putc`).
- **Secciones cortas con IF = 0**: `putc` (`console.lap`), `alloc_from` y
  `free_page` (`pmm.lap`), la contabilidad de candados, `bg_check_end`; ya lo
  estaban: la red (syscalls 12–22, IRQ e1000, `tcp_tick`; el shell solo hace
  `stat`), cada sector ATA, armar y retirar procesos (`zm_boot_bg`,
  `zm_halt_cmd`).
- **Syscall** (`usermode.lap`: `sys_user` → `lk_sys_enter`, cuerpo en
  `sys_body`, `lk_drop_owner` al volver). Máscara por número en
  `lk_sys_mask`. Si el shell tiene uno: `lk_park` forja el marco que vuelve a
  ejecutar el `syscall` con rax/rdi/rsi/rdx/r10/r8, rbp y **r12..r15 del
  usuario** (capturados con `save_context`, sin asm) y `bg_shell()`: la CPU
  pasa al shell, el dueño. `bg_eligible` no lo elige mientras el shell tenga
  lo que espera (`proc_lkw`): sin giro.
- **Se suelta** al volver, al ceder (`switch_to`, `bg_leave`, `wait_park`
  ocioso, `sys_exec` exitoso) y al morir (`release_proc` → `lk_slot_gone`:
  contador `muertos`; una espera retirada: `esperas-muertas`). Las esperas
  `sti; hlt` en primer plano (`udp_recv`, `tcp_sleep`) con `lk_sleep/lk_wake`.
- **Shell**: `run_command` toma `cmd_locks()` antes de parsear y suelta al
  final; reentrante; nunca espera (`viejos` cuenta si encontrara uno ajeno).
  `sched_go` los suspende mientras corren procesos en primer plano.
- **Traspaso** (`61696fd`): al soltar uno que alguien espera, el shell cede
  en el primer punto con IF = 1 (`lk_maybe_yield` desde `lk_shell_give` y
  `putc`; `shell_yield` en `bg_tick`). Lo encontró la prueba: sin eso un curl
  a httpd (que espera `LK_FS` por su `sitio`) vencía a los 8 s.
- **IRQ nunca toma un candado**: `bg_tick` y `timer_should_switch` llaman a
  `zm_cpu_reap`/`doom_reap` solo con `lk_quiet()`. Si no: el proceso de una
  zona con `cputot` cumplido deja la CPU en ese tick y no vuelve
  (`zone_kpend` en `bg_eligible`); uno que falla en anillo 3 queda `muere`
  (estado 7, `user_doom`) y la CPU va al shell. `lk_reap` (al soltar el último
  candado) los retira con las mismas líneas y códigos.
- **Orden**: FS antes que ZONE; CON último, por línea. Nadie espera teniendo
  un candado, así que no hay ciclo.
- **cputot/kill/zone halt** con un proceso que tiene o espera un candado:
  probado (e1, e2, e3).

Atómicos: Copihue tiene `swap`, `compare_exchange`, `fetch_add`, `fence`; con
una CPU alcanzó con IF = 0. **Pedidos a Copihue: ninguno** (no se tocó
`docs/PEDIDOS_COPIHUE.md`).

## 2. Shell apropiable (`61696fd`)

- `sched.lap` `bg_tick`: se quita `shell_pre` (y la variable): el PIT saca al
  shell en cualquier punto donde IF estaba en 1. `spin` ya no es ventana;
  `bg_wait` solo marca `shell_idle` (cede en el primer tick) y suelta `LK_CON`.
- Contador `nsw_cmd` (`lock` → `cmd=`): apropiaciones del PIT con el shell
  dentro de un comando, sin esperar tecla, no en spin, no cediendo.
- `shell.lap`: con zonas en bg ahora pasan `fs write/append/create/mkdir/rm/
  scrub/check/bigw/bigr`, `disk rd`, `rep <n> <cmd>[;...]` y `lock`.
- `usermode.lap` `uline_flush`: una línea de proceso de más de 128 bytes ya no
  se parte en segundo plano (`uline_cont`); partía las de `regs`.
- **No interrumpible y por qué**: lo de IF = 0 de arriba (corto o compartido
  con una IRQ) y las syscalls (diseño de SCHED, sin cambio).

## 3. `qemu_bigkernel_test.sh` (`9cab352`)

No se puede volver a «la .bss empieza pasados 3 MiB»: el fin de imagen va a
64 KiB (+ align) del tope de 4 MiB, así que haría falta una .bss menor de
1 MiB − 72 KiB = 974848 B, y mide 998521 B (512 KiB son las pilas de las 8
ranuras). Endurecida con relaciones que no dependen del tamaño: fin de imagen
del kernel grande a ≤ 76 KiB del tope (medido 74428 B; la primera cota de
72 KiB falló por el redondeo a KiB del relleno), `.bss` en el primer borde de
página tras `kernel.bin` (< 8 KiB) y de tamaño = suma de `kernel.asm` (+ < 8 KiB
de align), y lo de `kernel.bin` por encima de 2 MiB ≥ 2 MiB − .bss − 80 KiB
(medido 1024203 B, volcado y comparado). Sigue cubriendo segunda página de
2 MiB, .bss más allá de 3 MiB, relleno en memoria, BIOS y UEFI: verde.

## 4. Prueba (`bbe9bd2`)

`tests/qemu_shellpreempt_test.sh` (en `make qemu-test`; `make
qemu-shellpreempt-test`). Programas nuevos AXE2: `fsw` 4192 B (texto 2533) y
`falla` 4128 B (texto 204); no hay AXE1 nuevos.

| Sección | Cubre |
|---|---|
| (a) | httpd responde 3 curl (200 + página) durante `rep 250 fs bigr;fs ls;fs cat;zone list;ps;disk rd` (no spin): respuestas entre `rep begin` y `rep fin`, `cambios>0`; 250 `fs big r ... ok`, un solo CRC de `disk rd`; `lock cmd>0` |
| (b) | dos `fsw` (300 rondas de escribir/releer 3 archivos) + `rep 150` del shell escribiendo/leyendo: `mal=0`, archivos byte a byte, `fs scrub ok`, `parks fs` 3→209, `muertos>0` |
| (c) | `regs` arrancada con `lock run zone`: su wait espera (`espera=1`) y se re-ejecuta; rbx rsi r10 r8 r9 rdi en 0, w31 (−62, −1) |
| (d) | `cputot=300` → `cpu-stopped ... 300/300` entre `rep begin` y `rep fin` |
| (e1) | cputot con `LK_ZONE` del shell: `pendientes=1`, retiro después de `fin`, `150/150` exacto |
| (e2) | fallo de anillo 3 con candado tomado: `pendientes=1`, `user killed ... vec=14` después de `fin` |
| (e3) | `zone halt` con `fsw` esperando `LK_FS`: `espera=1`, `halted pag=0`, `esperas-muertas` 0→1, scrub ok |
| (e4) | errores distintos: candado inexistente (1, también `con`), ticks (2), run sin comando (3), usage, rep anidado/vacío, comando no permitido (no corre ninguno) |
| (f) | `zone bg fin` sin fuga, todo libre, `bug=0`, `viejos=0`, sin excepciones; solo `falla` murió |

**Contra `a718acf`** (imagen con `git archive a718acf` en `build/basesrc`; el
worktree `../shell-preempt-base` no se pudo leer desde esta sesión y se quitó):
**70 comprobaciones FAIL**. Primeras:

```
FAIL: rep no empezó: lapageria> rep 250 fs bigr /s/big 7;fs ls /s;fs cat /s/k;zone list;ps;disk rd 900 32|shell busy: zonas en segundo plano|lapageria>
FAIL: rep fin: []
FAIL: las respuestas de httpd no salieron durante rep: 0 entre rep begin (0) y rep fin (0)
FAIL: fs bigr durante rep: ok=0 bad=0 (esperaba 250 y 0)
FAIL: 'lock' debía dar '...': unknown command: lock (try 'help')|
FAIL: 'zone boot fz bg' no dio 'zone boot bg fz pid=1': zone fail 51 programa-inexistente|
FAIL: qemu_shellpreempt_test (70 comprobaciones)
```

Honesto: contra la base casi todo falla antes de lo semántico (no existen
`rep`, `lock`, `disk rd`, `fsw`, `falla`). Para ver lo semántico armé un
**híbrido** (`build/hybsrc`: `a718acf` + solo un `rep` sin candados, no
commiteado) y corrí `qemu_shellpreempt_test.sh <img> soloa` (solo (a), con
`fs ls/cat/stat`, `zone list`, `ps`, que la base ya permitía):

```
FAIL: rep ya había terminado cuando volvieron los curl: no prueba nada
FAIL: rep fin: [rep fin n=250 ticks=355 cambios=0 parks=0]
FAIL: las respuestas de httpd no salieron durante rep: 0 entre rep begin (61) y rep fin (2062)
FAIL: qemu_shellpreempt_test soloa (3 comprobaciones)
```

Con este kernel, `soloa`: `PASS` (3 respuestas durante el rep, `cambios=3`).

## 5. Docs

`docs/zonas.md`: comandos con zonas en bg, «Dónde se cambia de contexto»,
cputot, spin, `ps` (estado `muere`), sección nueva «Candados y shell
apropiable» (tabla de candados, reglas, traspaso, IRQ, dueño muerto, orden,
`lock`, `rep`, `disk rd`, qué no se interrumpe), «Prueba de SHELL-PREEMPT» y
«Lo que queda fuera». `docs/exec.md` (salida por líneas y `LK_CON`).
`CHANGELOG.md`, `README.md`. No se tocó `docs/seguridad.md` ni el tag.

## Qué NO se hizo / límites

- Granularidad: un candado por subsistema y por **comando** (el shell tiene
  `LK_FS` todo `fs ls`, no por llamada); una syscall nunca se interrumpe.
- `fs format/rollback/migrate`, los comandos de red que no son `stat` y los
  que arman procesos en primer plano siguen dando `shell busy` con zonas en bg.
- `nsw_cmd` en (a) es bajo (3): httpd duerme en `accept` casi siempre y no es
  elegible; en (d), con un proceso CPU-bound, las apropiaciones son muchas.
- `udp_park`, `tcp_park` y `wait_park` siguen forjando r12..r15 en 0 (solo
  `lk_park` los conserva); no cambió su comportamiento.
- La red no tiene candado durmiente: el shell la lee con `stat` sin
  consistencia entre campos (lecturas sueltas, sin corrupción).
- El traspaso cuesta hasta 1 tick de CPU ociosa (el shell espera con `hlt` al
  PIT). Sin prioridades.

## Cuenta de `ok` y tamaños

`make qemu-test` final (árbol de `bbe9bd2` + docs): **316 `ok`**, 0 FAIL,
salida 0, `qemu-uefi-test`, `qemu-uefi-blk-test` y la parte UEFI de
`qemu_bigkernel_test` corridas.

| | antes (`a718acf`) | después |
|---|---|---|
| `stage2.bin` (tope 4096) | 2521 B | 2521 B |
| `kernel.bin` | 744613 B | 782539 B (+37926) |
| `.bss` | 997753 B | 998521 B (+768) |
| fin de imagen (tope `0x800000`) | `0x5a961e` | `0x5b2d44` |

## Pedidos a Copihue

Ninguno: `irq_save/irq_restore`, `save_context` (para leer r12..r15 sin asm),
`interrupt fn` con `frame` y los atómicos existentes alcanzaron.
