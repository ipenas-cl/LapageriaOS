# SCHED: planificador apropiativo (el shell y las zonas en segundo plano avanzan a la vez)

Rama `sched-apropiativo`, desde `171a717` (main, PR 79: pin de Copihue
v0.45.28), y rebasada sobre `0c9636e` (main, PR 80: pin de Copihue
v0.45.29). Recompilada con v0.45.29: sin errores de compilación (ningún
`.lap` de `src/` usa `enum`, así que la regla nueva no aplica) y `make
qemu-test` completo en verde: 307 `ok`, sin FAIL. Sin push ni PR.

Commits, en orden:

| Commit | Qué |
|---|---|
| `9e65484` | paso 0: inventario y línea base en este archivo |
| `d095299` | 1: cambio de contexto apropiativo desde el PIT con zonas en segundo plano |
| `cc242c9` | 2: `NPROC` = 8 ranuras, pilas en la `.bss` con guarda, códigos propios |
| `1153f6b` | 3: wait bloqueante aunque no haya otro proceso listo |
| `bd456e5` | 4: `tests/qemu_sched_test.sh` y los programas `gasta`, `ptab`, `wblk` |
| `8e5e633` | 2b: sockets UDP y TCP para las 8 ranuras (lo encontró la batería completa) |
| `83dff55` | `qemu_bigkernel_test` sin depender de una `.bss` de menos de 1 MiB |
| (este) | 5: docs, CHANGELOG, README y este resumen |

## Paso 0: inventario (cómo estaba en `171a717`)

- **Zonas en segundo plano** (`sched.lap`, bloque `bg_*`). `zone boot <z> bg`
  armaba el proceso y volvía al prompt, pero los procesos solo avanzaban
  mientras el shell esperaba una tecla: `kbd_getc` → `bg_step` → `bg_run`
  (guardaba el shell con `save_context` en `shell_ctx` y reanudaba el marco
  del proceso). Volvía al shell una tecla (`bg_preempt`, desde el PIT), un
  recv/accept sin otro listo (`udp_park`/`tcp_park` con `q = -1` →
  `restore_context(shell_ctx)`) o el último exit. Con `bg_on` y `sched_on ==
  0` `irq_timer` solo llamaba a `udp_tick`: nadie planificaba.
- **PIT** (`irq_timer`): con `sched_on`, `zcpu_tick`, `udp_tick`,
  `timer_should_switch` (cuota, `cputot` vía `zm_cpu_reap`, tarea ociosa, y si
  no, el otro proceso cada tick). El cambio es `frame = saved_ksp + 120`.
- **Contexto**: `Ctx` (8 qwords) y `shell_ctx`/`resume_shell` para `sched_go`,
  `bg_run`, `enter_user` y las demos. El marco de un proceso: 20 qwords en su
  pila de TSS.rsp0 (`proc_ksp`), `forge` con GPR en 0. Syscalls con IF = 0
  (SFMASK 0x200).
- **Ranuras**: 2. Pilas fijas en la RAM baja (TSS.rsp0 0x60000/0x68000, syscall
  0x70000/0x78000) con guardas (`kguard_va`); 0x58000..0x90000 lleno. Tablas
  `[i64; 2]` en sched, fork, udp, tcp, usermode; `proc_pages[64]`,
  `proc_img[32]`; `uline[256]`; `tcp_fdmap[16]` y `udp_fdmap[16]` (4 dueños: 2
  ranuras y los dueños 2 y 3 de las autopruebas). `sys_fork` tomaba `1 - pp`.
  `exec.lap` `ex_*[2]` no son ranuras de proceso (las dos imágenes de `exec2`).
- **wait**: si el hijo vivía y no había `other_runnable`, `WAIT_E_ALIVE`.
- **Códigos**: `FORK_E_NOSLOT` -41 («la otra ranura»), `FORK_E_NPROC` -43.
  `zone fail 54 sin-proceso-libre` en tres casos distintos: sin ranura
  (`zm_boot_bg`, -54 en la syscall 32), `zone boot` sin bg con ranuras
  ocupadas, y el tope de procesos de la zona (`zm_build_err`). `zone_maxproc`
  fijo en 2 para las zonas con manifiesto.
- **Pruebas que contaban 2 ranuras**: `qemu_fork_test.sh` («fork again
  err=-41»), `qemu_zoneip_test.sh` (e) (54 con y sin bg), `qemu_shell_test.sh`
  (`vm kguard`: `cr2=0x60000 guards=8`).

**Línea base** (`171a717`): `kernel.bin` 715405 B, `.bss` 468648 B, fin de
imagen `0x521135`, `stage2.bin` 2521 B. `make qemu-test`: **300 `ok`**, sin
FAIL, UEFI corrido.

## 1. Cambio de contexto apropiativo (`d095299`)

- `irq_timer` (`idt.lap`): con `bg_on`, `bg_tick(frame - 120, frame.cs)`
  (`sched.lap`); sin `bg_on`, lo de antes (`timer_should_switch`).
- `bg_tick`: ronda `[ranura 0..7, shell]`, quantum `SCHED_Q` = 2 ticks. El
  shell que espera tecla cede en el primer tick; una tecla le devuelve la CPU
  en el tick siguiente. Un proceso con la cuota agotada sale en el acto y, si
  nadie más quiere la CPU, se la queda el shell (que espera con `hlt`).
  `bg_pick_from`, `bg_next`, `bg_eligible`, `bg_shell_wants`.
- **Shell**: su marco de interrupción (15 GPR + rip, cs, rflags, rsp, ss)
  queda en su propia pila; `shell_ksp` lo apunta y `shell_cr3` guarda su CR3.
  `bg_enter` (shell → proceso: CR3, TSS.rsp0, pila de syscall, `sched_on`) y
  `bg_leave` (proceso → shell: CR3, TSS.rsp0 0x86000, pila de syscall
  0x81000). `bg_shell` = `bg_leave` + `resume_frame`, para las syscalls que
  duermen y el último exit (`exit_current`, `udp_park`, `tcp_park`).
- **Dónde se cambia**: un proceso solo en anillo 3 (las syscalls corren con
  IF = 0; las que esperan dejan un marco para re-ejecutar el syscall); el
  shell solo en sus ventanas (`shell_pre`): `bg_wait` (desde `kbd_getc`,
  `cli`/`sti; hlt`) y `spin`. Fuera de una ventana el shell puede estar en el
  fs, el disco, la consola, el PMM, la red o las tablas de procesos (no
  reentrantes) y no se lo saca: es un candado grande del kernel. Documentado en
  el comentario del bloque y en `docs/zonas.md`.
- **cputot**: `zcpu_tick` y `udp_tick` en cada tick con `bg_on`; `zm_cpu_reap`
  (`zman.lap`) también desde una ventana del shell (con `sched_on == 0`
  retira todos los pendientes).
- **Registros**: un proceso vuelve con los GPR de su marco; uno forjado con 0
  (salvo rbp). Sin asm nuevo, sin `xmm`.
- `switch_to` solo pasa a listo al que corría (2 → 1): no despierta a uno en 4
  o 6. Comandos `spin <ticks>` y `ps` (permitidos con zonas en bg). Se quitan
  `bg_step`, `bg_run`, `bg_pick`, `bg_preempt`.
- Sin zonas en segundo plano nada de esto corre.

## 2. Más ranuras (`cc242c9`, `8e5e633`)

- `const NPROC = 8` (`sched.lap`). Tablas a `[i64; NPROC]`, `proc_pages` a
  `NPROC * 32`, `proc_img` a `NPROC * 16`, `uline` a `NPROC * 128`,
  `tcp_fdmap`/`udp_fdmap` a `(NPROC + 2) * 4`; bucles y cotas a `NPROC`.
- **Pilas**: `kstk_area` (`fork.lap`), `align(4096)` en la `.bss` (mitad alta
  compartida): 64 KiB por ranura, TSS.rsp0 y syscall de 32 KiB cada una con su
  página más baja sin hoja en la tabla de 4 KiB de la imagen (`nx_split`,
  `kguard_proc_va`). `vm kguard` comprueba las 16 y lee la de la ranura 1
  (`guards=24`, `cr2=0xffffffff80…`). Las guardas viejas de la RAM baja siguen.
- Ronda sobre N: `other_runnable`, `other_alive`, `eligible_proc`,
  `udp_ready_other` empiezan en la ranura siguiente.
- `sys_fork` toma `free_slot()`; `FORK_E_NOSLOT` -41 es la tabla llena (mismo
  hecho que «la otra ranura»). Pids de fork desde 9 (1..8 son de las ranuras
  del shell; con 8 ranuras el 3 chocaba).
- **Códigos**: 54 queda solo para el tope de procesos de la zona. Nuevos: 66
  `tabla-llena` (`zone boot bg`, -66 en la syscall 32) y 67
  `zonas-en-segundo-plano` (`zone boot` sin bg con zonas en bg vivas). 64 y 65
  sin usar (sus negativos son de wait). Clave `procs=1..8` (2 si falta); la
  global, `NPROC`.
- **2b**: la batería completa encontró `tcp test fail 5`: `tcp_listen_at` y
  compañía tenían la cota `me > 3` (y UDP `owner > 3`, `udp_fdmap[16]`): un
  proceso en las ranuras 4..7 recibía -22 al abrir un socket. Dueños de las
  autopruebas a `UDP_K0/K1`, `TCP_K0/K1` (8 y 9).

## 3. wait bloqueante (`1153f6b`)

`sys_wait` sin `flags & 1` con el hijo vivo: `wait_park` duerme al padre
(estado 6, marco que re-ejecuta el syscall) y da la CPU a otro listo; si no
hay, con zonas en bg vuelve al shell, y si no, a la tarea ociosa (`idle_loop`,
`hlt`; `timer_idle_switch` reanuda al primero que quede listo). Sin espera
activa. `exit_current` despierta al padre; su wait recoge al zombi y da
`(pid, código)` en `(rax, rdx)`. `release_proc` también despierta a un padre en
wait (hijo retirado por halt, kill o cputot). Códigos sin cambio; -61 solo con
`flags & 1`; `rdx = WAIT_NOCODE` en todo error.

## 4. Pruebas (`bd456e5`, `8e5e633`, `83dff55`)

`tests/qemu_sched_test.sh` (en `make qemu-test`, y `make qemu-sched-test`),
QEMU propio con e1000 y slirp:

| Sección | Cubre |
|---|---|
| (a) | httpd en zona bg contesta 200 a curl **durante** `spin 600` (el curl vuelve antes de `spin fin`; `cambios` > 0) |
| (b) | dos `gasta` CPU-bound: los ticks de cada uno en `ps` crecen los dos; `switch timer` crece |
| (c) | `cputot=400`: `zone cpu-stopped gt` sale entre `spin begin` y `spin fin`; `zone list` `cpu-stopped` |
| (d) | `ptab`: -41 con 7 hijos; -43 con `procs=3`; syscall 32 -1 (zona) y -66 (global); `zone boot bg` 66, sin bg 67; `ps` con 8; `procs=9` 43, `procs=0` 42; liberar una ranura y fork vuelve a andar |
| (e) | `wblk`: wait bloqueante con el hijo dormido en recv y nadie más listo → pid y 42; bordes -60, -65 (0 y -5), -62, -63, -61 (WNOHANG), con rdx=-1; en bg (ranuras 4 y 5, cuatro `gasta` corriendo) el shell contesta `ticks` mientras el padre duerme |
| (f) | `zone bg fin` sin fuga, nadie muerto por un fallo ni excepción |

Programas nuevos (AXE2, `fork plant`): `gasta` 4128 B (1 página, sin datos),
`ptab` 4215 B, `wblk` 4253 B. No hay AXE1 nuevos (el tope de 4080 B no aplica).

**Contra `171a717`** (imagen armada con `git archive 171a717` en `build/`)
la prueba falla con **57 comprobaciones**. Las primeras líneas:

```
FAIL: spin no empezó: lapageria> spin 600|shell busy: zonas en segundo plano|lapageria>
FAIL: spin fin: []
FAIL: 'zone boot g1 bg' no dio 'zone boot bg g1 pid=1': zone fail 51 programa-inexistente|
FAIL: ps switch: unknown command: ps (try 'help')|
FAIL: g1 no avanzó durante spin:  ->
FAIL: el PIT no cambió de proceso a proceso: switch timer  ->
FAIL: no salió 'zone cpu-stopped gt pid=1 ticks=400/400':
FAIL: 'zone create /m/pt' debía dar 'zone created 2 pt defined': zone fail 35 clave-desconocida|
FAIL: 'zone create /m/p9' debía dar 'zone fail 43 limite-enorme': zone fail 35 clave-desconocida|
FAIL: pt: falta 'ptab full n=7 err=-41':
FAIL: 'zone boot zq bg' debía dar 'zone fail 66 tabla-llena': zone fail 51 programa-inexistente|
FAIL: exec wblk: el wait bloqueante no dio el pid del hijo y 42:
FAIL: wb: el wait bloqueante en segundo plano no despertó con 42
FAIL: qemu_sched_test (57 comprobaciones)
```

Honesto: contra la base, (b)–(e) fallan antes de llegar a lo semántico porque
`gasta`, `ptab` y `wblk` no existen allí, `spin`/`ps` no existen y `procs=` es
clave desconocida. No armé una imagen híbrida (base + programas nuevos) para
ver, por ejemplo, el -61 viejo del wait bloqueante en `wblk`.

**Pruebas existentes adaptadas** (y por qué):

- `qemu_fork_test.sh`: con 8 ranuras un segundo fork ya no falla. `fork`
  (`src/user/fork.lap`) llena la tabla con hijos que salen y quedan zombis:
  `fork again err=-41 n=6` y `fork reaped=6`. El pid del hijo es >= 9 (antes
  >= 3). El significado de -41 no cambió (no hay ranura libre).
- `qemu_zoneip_test.sh` (e): `zone boot zr` sin bg con zonas en bg da 67 (antes
  54). Se quitó `zone boot zr bg` → 54: con 8 ranuras arranca; la tabla llena
  (66) la prueba `qemu_sched_test.sh` (d).
- `qemu_shell_test.sh`: `vm kguard` espera `guards=24` y `cr2` en la guarda de
  la ranura 1 (`0xffffffff80…`, antes `0x60000`).
- `qemu_bigkernel_test.sh`: exigía que la `.bss` empezara pasados 3 MiB y más
  de 1 MiB de relleno por encima de 2 MiB; las dos dependen de una `.bss` de
  menos de ~960 KiB (el relleno se calcula para llenar la región de 4 MiB).
  Ahora: la `.bss` empieza después de `kernel.bin` y termina pasados 3 MiB, y
  más de 512 KiB de relleno sobre 2 MiB. BIOS y UEFI verdes.

**Lo que encontré depurando la prueba**: dos falsos cuelgues eran de la
prueba, no del kernel (la salida de una zona en bg hace que el shell vuelva a
mostrar el prompt y el bucle creía que `spin` había terminado; `want` miraba
antes de que llegara la línea). Se arregló en la prueba (`spin fin` en vez de
contar prompts; `want` y `wantbg` reintentan).

## 5. Docs (último commit)

`docs/zonas.md`: «Zonas en segundo plano» reescrita, «Planificador
apropiativo (SCHED)» (ronda, quantum, el shell y su marco, qué se protege y
cómo, cputot, `spin`, `ps`), «Ranuras y pilas» (mapa de `kstk_area`, guardas,
pids, dueños UDP/TCP), «Prueba de SCHED», clave `procs`, códigos 54/64–67,
«Lo que queda fuera». `docs/exec.md`: ranuras, -41, pids de fork, wait
bloqueante, -61. `CHANGELOG.md` y `README.md`.

## Qué NO se hizo / límites

- El shell no es apropiable fuera de sus ventanas: un comando que toca el fs,
  el disco, la consola o la red corre con los procesos quietos (candado
  grande). Solo `spin` y la espera de tecla son ventanas. No hay candados finos.
- Una syscall nunca se interrumpe (IF = 0); una espera con `sti; hlt` dentro de
  una syscall solo queda en primer plano (sin zonas en bg).
- Sin prioridades ni quantum por zona; sin COW; sin FPU/SSE en el contexto
  (no se usan); una sola CPU; `NPROC` > 8 cuesta 64 KiB de `.bss` por ranura.
- La ronda en primer plano (`timer_should_switch`) sigue cambiando cada tick.

## Cuenta de `ok` y tamaños

**Batería final**: `make qemu-test` completo sobre `83dff55` (el último commit
solo cambia docs): **307 `ok`**, sin FAIL, salida 0, con las pruebas UEFI
corridas (`qemu-uefi-test`, `qemu-uefi-blk-test` y la parte UEFI del kernel
grande). Son los 300 de la base más los 7 de `qemu_sched_test.sh`. Antes de
ese verde la batería falló dos veces y lo arreglé: `tcp test fail 5` (sockets
de las ranuras 4..7, `8e5e633`) y `qemu_bigkernel_test` (`83dff55`).

| | antes (`171a717`) | después |
|---|---|---|
| `stage2.bin` (tope 4096) | 2521 B | 2521 B |
| `kernel.bin` | 715405 B | 744613 B (+29208) |
| `.bss` | 468648 B | 997753 B (+529105: 512 KiB de pilas de las 8 ranuras y las tablas) |
| fin de imagen (tope `0x800000`) | `0x521135` | `0x5a961e` |

## Pedidos a Copihue

Ninguno. No hizo falta nada nuevo: el cambio de contexto usa `interrupt fn`
con `frame` (reapuntar el marco), `resume_frame` (naked, ya estaba) y
`align(4096) let` con `const` en el tamaño; nada se rodeó.
