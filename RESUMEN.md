# PIN25: pin de Copihue v0.45.26 y prueba de registros limpios tras una syscall

Rama `pin-v0.45.25`, desde `89efed9` (main, PR 74 / PIN24); rebasada sobre `b55894d` (main, PR 75 / ZONAS-01).

## Línea base (`89efed9`, pin v0.45.24)

`kernel.bin` 656800 B, `.bss` 467540 B, fin de imagen `0x5127f4` (tope
`0x800000`), `stage2.bin` 2521 B. `make qemu-test`: 272 `ok`.

## Pin v0.45.24 → v0.45.25

`COPIHUE_COMMIT ?= v0.45.25`. `git -C build/copihue rev-parse HEAD` =
`d18750515ebfe87b8832cd8395c38ee05e6d136c`.

### Qué rompió

**Nada que no compilara.** Los cinco cambios anunciados de v0.45.25:

1. Llamada suelta que devuelve un enum: ninguna en el árbol.
2. Sentencia que solo calcula un valor: ninguna.
3. Dirección de una función que devuelve enum, struct o slice: ninguna.
4. Slots del marco en qwords enteros: cambia el `-S` del kernel en dos
   funciones, `gdt_load` y `idt_init`. El local `gdtr`/`idtr: DescPtr`
   (packed, 10 bytes) pasa de `rbp-26` a `rbp-32`. Cada función escribe
   `limit` y `base` y ejecuta `lgdt`/`lidt` por la dirección de ese mismo
   local, y no hay locales después de él: lo que se carga es lo mismo. El
   `-S` de `boot`, `stage2`, el cargador UEFI y los 24 programas de usuario
   es igual salvo la línea de versión.
5. Epílogo de `syscall fn`: seis `xor` (`rbx`, `rsi`, `rdi`, `r8`, `r9`,
   `r10`) antes de `sysret`. `sys_user` devuelve dos valores, así que `rdx`
   no lo pone en cero el compilador: lo pone el kernel (0, o en wait el
   código / `WAIT_NOCODE`).

## Prueba nueva: `regs`

`src/user/regs.lap` (AXE1, sin datos), embebido en el kernel y escrito en el
disco por `fork plant` como `regs`. Reserva 128 bytes de su pila, guarda la
base en `r12`, pone un centinela distinto en `rbx`, `rsi`, `rdx`, `r10`, `r8`,
`r9` y `rdi`, hace la syscall y guarda los registros justo después (por
`r12`, antes de cualquier otra instrucción). Cuatro casos:

- `t28`: cpu_ticks (28).
- `t0`: syscall 0, sin manejador; vuelve por el final de `sys_user`.
- `w31`: wait(99, 1), sin bloquear: `(-62, -1)` = (WAIT_E_NOENT, WAIT_NOCODE).
  Aquí `rdi` = 99 y `rsi` = 1 son argumentos, no centinelas.
- `t32`: zone_ctl (32, ZONAS-01) con op = el centinela de `rdi`, fuera de 1..3:
  operación desconocida, `rax` = -22 y `rdx` = 0. No toca ninguna zona.

`tests/qemu_fork_test.sh` (sección 7) exige 0 en `rbx rsi rdx r10 r8 r9 rdi`
en `t28`, `t0` y `t32`, y en `w31` 0 en `rbx rsi r10 r8 r9 rdi` con `rax` = -62 y
`rdx` = -1.

Salida con v0.45.25 (pasa):

    regs t28 rbx=0000000000000000 rsi=0000000000000000 rdx=0000000000000000 r10=0000000000000000 r8=0000000000000000 r9=0000000000000000 rdi=0000000000000000 rax=000000000000000c
    regs t0 rbx=0000000000000000 rsi=0000000000000000 rdx=0000000000000000 r10=0000000000000000 r8=0000000000000000 r9=0000000000000000 rdi=0000000000000000 rax=0000000000000000
    regs w31 rbx=0000000000000000 rsi=0000000000000000 rdx=ffffffffffffffff r10=0000000000000000 r8=0000000000000000 r9=0000000000000000 rdi=0000000000000000 rax=ffffffffffffffc2
    regs t32 rbx=0000000000000000 rsi=0000000000000000 rdx=0000000000000000 r10=0000000000000000 r8=0000000000000000 r9=0000000000000000 rdi=0000000000000000 rax=ffffffffffffffea

Salida del mismo árbol compilado con v0.45.24 (falla):

    regs t28 rbx=0000000000000000 rsi=5f5f000000005f07 rdx=0000000000000000 r10=5a5a000000005a06 r8=5a5a000000005a06 r9=5858000000005804 rdi=000000000000001c rax=000000000000000d
    regs t0 rbx=0000000000000000 rsi=5f5f000000005f07 rdx=0000000000000000 r10=5a5a000000005a06 r8=5a5a000000005a06 r9=5858000000005804 rdi=0000000000000000 rax=0000000000000000
    regs w31 rbx=0000000000000000 rsi=ffffffffffffffc2 rdx=ffffffffffffffff r10=5a5a000000005a06 r8=5a5a000000005a06 r9=5858000000005804 rdi=000000000006ff20 rax=ffffffffffffffc2
    regs t32 rbx=0000000000000000 rsi=5f5f000000005f07 rdx=0000000000000000 r10=5a5a000000005a06 r8=5a5a000000005a06 r9=5858000000005804 rdi=5f5f000000005f07 rax=ffffffffffffffea

    FAIL: regs t28: rsi volvió con 5f5f000000005f07 a anillo 3, no 0 (fuga de registros tras la syscall)

Con v0.45.24: `rsi` trae el centinela que el programa puso en `rdi`
(`0x5f5f…5f07`; el prólogo de `sys_user` mueve los argumentos), `r10` y `r8`
traen el centinela de `r10`, `r9` el de `r8`; `rdi` trae 0x1c = 28, el número
de syscall; en wait, `rsi` trae -62 (el resultado) y `rdi` `0x6ff20`, una
dirección de la pila de syscall. `rbx` volvió en 0 en las dos versiones y
`rdx` también en `t28`/`t0` (lo pone el kernel): la prueba los revisa igual.

Centinelas: ninguno es 0, ni un código de error, ni -1. Un registro que
vuelve con su centinela (el kernel no lo tocó) y uno que vuelve con un dato
del kernel son los dos fuga, y se imprimen tal cual.

## Subida a v0.45.26 (mismo PR, antes de mergear)

`COPIHUE_COMMIT ?= v0.45.26`. Se borró `build/copihue`; `git -C build/copihue
rev-parse HEAD` = `6dec2a9aa6d54ea7f6042b7315b4ee7af55de033`.

**Qué rompió: nada.** Compila el árbol entero, incluida la syscall 32 y el
código de zonas. De los cambios de v0.45.26: ningún local pide más de 16 de
alineación; ningún `let` guarda un enum que nunca se lee; ningún método
devuelve un enum; las direcciones de `interrupt fn` y `syscall fn` se usan
solo como número (`set_gate`, `wrmsr`). El `-S` del kernel, `boot`, `stage2`,
el cargador UEFI y los programas de usuario es igual con v0.45.25 y v0.45.26
salvo la línea `; Generated by Copihue`.

**`xmm`: no se extiende la prueba.** v0.45.26 evita que una `syscall fn` o
`interrupt fn` escriba `xmm` cuando se compila hosted `-O2`; en `--flat` no
los escribía, y `build/kernel.asm` no tiene ninguna instrucción `xmm`. No los
pone en cero: anillo 3 recibe sus propios `xmm` intactos, igual con las dos
versiones, así que no hay un FAIL contra v0.45.25 que mostrar. Además el
arranque no prende SSE (`CR4` solo prende PAE, bit 5; falta `OSFXSR`, bit 9):
una instrucción `xmm` en anillo 3 daría `#UD`. Para probar `xmm` habría que
prender SSE, que es otro cambio.

## Cuenta de `ok` y tamaños

| | antes de zonas (`89efed9`, v0.45.24) | PIN25 antes del rebase | main con zonas (`b55894d`, v0.45.24) | PIN25 rebasado (v0.45.25) | PIN25 con v0.45.26 |
|---|---|---|---|---|---|
| `make qemu-test` | 272 `ok` | 273 `ok` | 285 `ok` | 286 `ok`, exit 0, ningún `FAIL` | 286 `ok`, exit 0, ningún `FAIL` |
| `kernel.bin` | 656800 | 664997 (+8197) | 682310 | 690507 (+8197) | 690507 (igual) |
| `.bss` | 467540 | 467540 | 468392 | 468392 | 468392 |
| fin de imagen | `0x5127f4` | `0x5147f9` | `0x518eee` | `0x51aef3` | `0x51aef3` |
| `stage2.bin` | 2521 | 2521 | 2521 | 2521 | 2521 |

El kernel crece por la imagen `regs` embebida (AXE1 de 1418 B con el caso t32; el `.lap` que
la embebe son ~8 KB de escrituras).

## Límites

- Solo se prueba la vuelta por `sysret`. Un proceso que vuelve por
  `resume_frame` (yield, hijo de fork, wait que durmió) recibe el marco de
  `forge`, con los GPR en 0, o el marco que guardó el timer.
- `rbp` y `r12`–`r15` no se revisan: Copihue dice que el cuerpo los conserva.
  Los `xmm` no se ponen en cero (Copihue lo dice).
- `regs` usa `asm("...")` en funciones `naked` y `r12` como base de la foto.

---

# Resumen anterior en main: ZONAS-01 (PR 75)


Rama `zonas-contenedor`, rebasada sobre `89efed9` (main, PR 74 / PIN24: pin
de Copihue v0.45.24 y wait con retorno doble). La base original del trabajo
fue `3abaec5` (PR 73 / WEB). El único conflicto del rebase fue este
RESUMEN.md; el Makefile quedó en `COPIHUE_COMMIT ?= v0.45.24` y las syscalls
31 (wait, rax+rdx) y 32 (zone_ctl) no se pisan. Tras el rebase, la syscall 32
tiene que devolver `(r, 0)` porque `sys_user` ahora es `-> (i64, i64)`.

El trabajo de zonas se hizo en dos sesiones sobre `3abaec5`: la primera se
cortó por el límite de sesión con todo sin commit; la segunda lo revisó,
terminó docs y pruebas, y lo commiteó en tres partes:

| Commit | Qué |
|---|---|
| `fb123a3` | ZONAS: códigos propios para ruta fuera de la raíz (-13) y cuota (-42) |
| `8ce216d` | FS: `fs append` en el shell y `fs_clone_dir` |
| `2fa314f` | ZONAS: zonas con manifiesto (create/boot/halt/list), tope total de CPU y syscall 32 |
| (este) | RESUMEN.md |

Los dos primeros se compilaron aparte (`make all` en un worktree en ese
commit); la suite completa se corrió sobre el último.

## Paso 0: lo que ya existía (`3abaec5`)

- **Ranuras**: 8 zonas contando la global (`zone_live`, `zone_name`,
  `zone_cap`, `zone_mask`, `zone_nproc`/`zone_maxproc` = 2, `niega`, `fuga`,
  `max`). `zone.lap`.
- **Comandos** (`cmd_zone`): `create <nombre> <páginas>`, `destroy`, `rm`,
  `ls`, `exec <zona> <prog>`, `plant`, `cpu`, `net`, `sched`, `fork`,
  `trace`, `pair`, `parcpu`, `fail <n>`.
- **Raíz**: `/zonas/<nombre>` (`zone_mkroot`); las syscalls 6/7 reciben un
  nombre relativo y el kernel antepone la raíz (`zone_resolve`). `..`, `.`,
  rutas absolutas, componentes vacíos, bytes raros y 16 sin NUL se negaban
  con **-1** (`zone_path_denied`), el mismo valor que una syscall fuera de la
  máscara. Archivo inexistente dentro de la raíz: -7.
- **Cuota de páginas**: `zone_cap`; la syscall 8 sobre el tope daba **-1**
  (otra vez el mismo valor). Armar un proceso que no cabe: `zone fail 6`;
  `FORK_E_QUOTA` = -42 en `fork`.
- **Máscara de syscalls**: por zona, por defecto 1, 5, 6, 7, 8; `zone net`,
  `sched`, `fork`, `trace` agregan bits.
- **CPU**: cuota por ventana de 20 ticks (`zcpu_q`, `zone cpu`), tope duro con
  `idle_loop`: con la cuota agotada la zona sale de la CPU hasta la ventana
  siguiente. Contadores `zcpu_use`, `zcpu_tot`, `cont`, `thr`, `idle`, `solo`
  (`sched.lap`). No había tope total ni estado «detenida».
- **fs**: copy-on-write con raíces publicadas, snapshots (8), `fs_gc` por
  alcanzabilidad, `fs rollback`. No había clon de un directorio.
- **Red**: IP fija 10.0.2.15 escrita a mano en `net_ip`, ARP, ICMP y en cada
  trama que arman `udp.lap` y `tcp.lap`.
- **Sin**: manifiesto, estados, `boot`/`halt`, tope total de CPU, códigos de
  error propios por caso.

Línea base de `3abaec5`: `kernel.bin` 656800 B, `.bss` 467540 B, fin de
imagen `0x5127f4` (tope `0x800000`), `stage2.bin` 2521 B (tope 4096).
`make qemu-test`: exit 0, **271 `ok`**, ningún `FAIL` (las líneas con
«FAIL» son `ok` que citan el texto esperado, p. ej. `uefi: FAIL step=…`), UEFI corrió (`qemu_uefi_test`,
`qemu_uefi_blk_test`).

## Qué se hizo, por punto

### a) Manifiesto (`src/kernel/copihue/zman.lap`)

- Formato: `clave=valor` por línea, sin espacios; `#` y líneas vacías no
  cuentan; hasta 256 bytes y 80 por línea; claves `name` (1..8 letras o
  dígitos, obligatoria), `program` (1..15 bytes, sin `/`, obligatoria), `mem`
  (1..4096, 16 si falta), `cpu` (1..20 por ventana), `cputot` (1..100000
  ticks totales), `syscalls` (lista `n,n,...` de las permitidas a un
  manifiesto), `base` (directorio a clonar), `ip` (se rechaza, ver d).
  `zm_parse`, `zm_line`, `zm_value`, `zm_num`, `zm_syscalls`,
  `zm_sys_allowed`.
- `zone create <manifiesto>` (`zm_create`; `zone_create` deriva ahí cuando
  hay un solo argumento): valida todo, toma ranura, arma la raíz y deja la
  zona `defined`.
- `zone boot <nombre>` (`zm_boot_cmd`): lee el AXE del manifiesto, arma el
  proceso en la zona, `running`; el shell espera hasta que termina y dice
  `zone boot end <n> estado=<e> pag=<p>`.
- `zone halt <nombre>` (`zm_halt_cmd`/`zm_halt`): retira los procesos de la
  zona (`release_proc`: páginas, tablas y cupo vuelven), `halted`; la ranura,
  la raíz y el manifiesto se quedan. No es `destroy`.
- `zone list` (`zm_list`): estado, `mem=usadas/tope`, `max`, `cpu=q/20`,
  `ticks=cobrados/tope`, `prog`.
- Estados (`zone_st`, constantes `ZS_*` en `zone.lap`): `defined`,
  `running`, `exited`, `halted`, `cpu-stopped`; la global sale como `global`
  y una zona vieja como `sin-manifiesto`.
- **Syscall 32 `zone_ctl`** (`zm_sys_ctl`, `usermode.lap`): boot / halt /
  estado desde un proceso de la zona global. Hace falta porque el shell no es
  un proceso: mientras una zona corre, el shell está dentro de `zone boot`,
  así que `zone halt` desde el shell nunca ve una zona `running`. Programa de
  prueba `src/user/zctl.lap` (`zone ctl` lo graba; AXE2, 1378 B de texto).
- `fs append <ruta> <texto>` (`shell.lap`): para escribir el manifiesto
  línea a línea desde el shell.
- Una zona con manifiesto no acepta `zone exec/net/sched/fork/trace/pair`
  (código 59): su máscara y programa son los del manifiesto.

### b) Raíz por zona

- La raíz es `/zonas/<nombre>` como antes. La negación de ruta ahora tiene
  código propio: **-13** (`ZONE_E_ESCAPE`, `zone_path_denied`); máscara
  sigue en -1; inexistente dentro de la raíz sigue en -7. `zone.lap`.
- **Clon barato**: con `base=<dir>`, `/zonas/<nombre>` nace con
  `fs_clone_dir` (`fs.lap`): una entrada de directorio nueva que apunta al
  mismo inodo que la base; no se copia ningún bloque. Es correcto porque el
  fs nunca escribe en su lugar (cada cambio arma bloques nuevos hasta la
  raíz), `fs_remove`/`fs_remove_tree` solo desenlazan y `fs_gc` libera por
  alcanzabilidad. `zm_mkroot`. Probado: mismo `ino` en `fs stat` de la base y
  del clon, y escribir en la zona no cambia la base.

### c) Límites que se cumplen

- **Memoria**: la syscall 8 sobre el tope da **-42** (`ZONE_E_QUOTA`, mismo
  valor que `FORK_E_QUOTA`) en `zone_sys_alloc`. ztest lo prueba desde la
  zona (`zone quota ok` + 40 pedidos más, `hold`), `max=12` con `mem=12`.
  Si `mem` no alcanza ni para armar el proceso, `zone boot` da 55 y la zona
  sigue `defined`.
- **CPU, semántica**: `cpu` es la cuota por ventana de siempre (frena, no
  detiene). `cputot` es un **tope total explícito**: ticks cobrados desde el
  último `boot`. En el tick en que `zcpu_tot` llega a `cputot`
  (`zm_cpu_charge`, llamado desde `zcpu_tick` en `sched.lap`) la zona pasa a
  `cpu-stopped` y `zm_cpu_reap` (desde `timer_should_switch`) retira sus
  procesos: los que no corren en ese tick; el que corre en el primer tick en
  anillo 3 (o en el acto si esperaba en la tarea ociosa). Sale con código
  300 (`EXIT_CPUSTOP`) y una línea `zone cpu-stopped <n> pid= ticks=a/b`.
  Se reanuda con `zone boot` (contador en 0). Los ticks dentro de una
  syscall también se cobran, así que se puede pasar por unos pocos: la
  prueba admite 30..35 con `cputot=30` (se vio 30).

### d) IP virtual por zona — **no implementado**

No es viable sin reescribir partes de la pila: 10.0.2.15 está escrita en
`net_ip` (descarta otro destino), en ARP y en el armado de cada trama UDP y
TCP (IP de origen y pseudo-cabecera del checksum). Haría falta una tabla de
IP locales para `net_arp`/`net_ip`, que cada socket guarde su IP local y
zona y la entrega filtre por (IP, puerto), que el envío tome la IP del
socket, y un `hostfwd` de QEMU hacia la IP del invitado. Para no aceptarlo
y no cumplirlo, la clave `ip=` se rechaza con `zone fail 48
ip-no-soportada`. Anotado en `docs/zonas.md`, «Lo que queda fuera».

### e) Error ≠ denegación ≠ inexistente

Códigos `zone fail 30..59`, cada uno con nombre (`zm_slug`), sin cruzarse
con los viejos (4, 6, 11, 16). La syscall 32 devuelve los suyos negados y
nunca -13 ni -42. Lo pedido:

| Caso | Código |
|---|---|
| zona inexistente (boot/halt) | 30 `zona-inexistente` |
| manifiesto inexistente | 31 `manifiesto-inexistente` |
| manifiesto ilegible / largo | 32 / 33 |
| línea sin `=` | 34 |
| clave desconocida / repetida | 35 / 36 |
| valor no numérico | 37 |
| falta `name` / `program` | 38 / 39 |
| nombre inválido (9 caracteres, `.`) | 40 |
| nombre duplicado | 41 |
| límite 0 | 42 `limite-cero` |
| límite enorme | 43 `limite-enorme` |
| boot de una zona ya activa | 44 (syscall 32: -44) |
| halt de una zona que no corre | 45 |
| halt/boot de una zona sin manifiesto o la global | 50 |
| sin ranuras | 46 |
| además | 47 programa inválido, 48 ip, 49 syscall no permitida, 51..55 programa/proceso/memoria al arrancar, 56..58 base/raíz, 59 comando viejo sobre zona con manifiesto |

Sin prueba propia: 52, 53, 54 (desde el shell), 57 y 58 (dicho también en
`docs/zonas.md`).

### f) Pruebas y docs

- `tests/qemu_zones_test.sh`, agregada a `make qemu-test` después de
  `qemu_fork_test.sh`.
- `docs/zonas.md`: sección «Zonas con manifiesto (ZONAS-01)» (formato,
  comandos, syscall 32, estados, límites, raíz, tabla de códigos, prueba, lo
  que queda fuera) y la tabla «Errores del programa» con -13 y -42.
  `docs/fs.md`: `fs append` y `fs_clone_dir`. `docs/red.md`: `/estado` en
  una zona ahora da -13.

## Qué prueba cubre cada cosa (`tests/qemu_zones_test.sh`)

| Punto | Línea que exige |
|---|---|
| a) create / list | `zone created 1 mq defined`; `zone list 1 mq estado=defined mem=0/12 max=0 cpu=0/20 ticks=0/- prog=ztest` |
| a) boot / exited | `zone boot mq running` … `zone boot end mq estado=exited pag=0`, sin `zone leak` |
| b) raíz | ztest: `zone fs ok`, `zone fs denied`, `zone fs denied create`, `zone escape denied` (las negaciones son -13 y `c` da -7 dentro de ztest); `fs cat /zonas/mq/n` = `fs live Z`; `fs cat n` = `fs fail 7` |
| b) clon | `ino` de `fs stat /img/q` = `ino` de `fs stat /zonas/hog/q`; tras `fs write /zonas/hog/q y`, `fs cat /img/q` sigue `fs live k9` |
| c) memoria | `zone quota ok`, `zone quota hold` (-42 y 40 más); `zone list … mq estado=exited mem=0/12 max=12` |
| c) CPU | `zone cpu-stopped hog pid=1 ticks=N/30` con 30 ≤ N ≤ 35; `zone boot end hog estado=cpu-stopped pag=0`; `zone list 2 hog estado=cpu-stopped mem=0/16 … ticks=N/30`; reanudar: `estado=exited`, ticks < 30 |
| c) halt (syscall 32) | `zctl st0=1`, `boot=0`, `st1=2`, `boot2=-44`, `halt=0`, `zone halted hz pag=0`, `st2=4`, `halt2=-45`, `nohalt=-30`, `noboot=-30`, `glob=-50`, `legacy=-50`, `op=-22`, `reboot=0`, `lineas=13`; `hz` dos veces `running` y al final `exited mem=0/16` |
| e) bordes | un `want … "zone fail <n> <nombre>"` por caso: 30 (boot/halt `nada`, boot sin nombre), 31, 32 (`/m` directorio), 33 (5 líneas de 61), 34, 35, 36, 37 (`abc`, `-1`, `1,,5`), 38, 39, 40 (`abcdefghi`, `a.b`), 41, 42 (mem/cpu/cputot 0), 43 (mem 4097 y 20 cifras, cpu 21, cputot 100001), 44/45 (zctl y `zone halt hog`/`abcdefgh`), 46 (8 ranuras), 47, 48, 49 (9 y 32), 50 (`lz`, `global`), 51, 55, 56, 59; nombre de 8 y `mem=4096` aceptados |

Las pruebas viejas de zonas siguen: `qemu_iso_test` (ataques de zona.lap con
-13 y -42), `qemu_zswitch_test`, `qemu_cpu_test`, ataques de anillo 3 y
`qemu_http_test` (e) con `syscall 7 = -13`.

## Línea FAIL contra el código viejo

`tests/qemu_zones_test.sh` sobre la imagen de `3abaec5` (worktree aparte,
`make all` con el mismo compilador):

```
FAIL: fs append /m/mq name=mq: fs fail 11|
```

Falla en el primer paso: el shell viejo no tiene `fs append`. (Tampoco tiene
`zone create <manifiesto>` — con un solo argumento la forma vieja da
`zone fail 11` —, ni `boot`/`halt`/`list`, -13 ni -42.)

## Resultado

`make qemu-test` en `2fa314f` (sobre `3abaec5`, pin v0.45.19): exit 0,
**284 `ok`** = 271 de esa línea base + 13 de `qemu_zones_test`
(`PASS: qemu_zones_test`, 1:47 sola), ningún `FAIL`, UEFI corrió
(`ok qemu_uefi_test`, `blk elige AHCI solo`). Lo volví a correr sobre
`f3937be` (solo cambió este RESUMEN): otra vez **284 `ok`**, 0 `FAIL`,
log en `/Users/admin/lapageriaos-work/zonas-final-qemu.log`. Las pruebas
viejas de zonas (`qemu_iso_test`, `qemu_zswitch_test`, `qemu_cpu_test`,
ataques de anillo 3, `qemu_http_test`) siguen en verde.

Tras el rebase sobre `89efed9` (PIN24, línea base 272 `ok`, pin v0.45.24)
corrí `make all` con Copihue `40b815ea3513a5e2b1d4dc5f33441557d4142a10`
(v0.45.24; borré `build/copihue` porque estaba en v0.45.19) y `make qemu-test`
completo: exit 0, **285 `ok`** = 272 de PIN24 + 13 de `qemu_zones_test`,
ningún `FAIL`, UEFI y `qemu_bigkernel_test` incluidos. Log:
`/Users/admin/lapageriaos-work/zonas-rebased-qemu.log`. Tamaños iguales a
los de ZONAS-01 sobre `3abaec5` (`kernel.bin` 682310 B, `.bss` 468392,
fin `0x518eee`, `stage2.bin` 2521 B).

## Tamaños

| | `3abaec5` | ZONAS-01 | Δ |
|---|---|---|---|
| `stage2.bin` (tope 4096) | 2521 B | 2521 B | 0 |
| `kernel.bin` | 656800 B | 682310 B | +25510 |
| `.bss` | 467540 B | 468392 B | +852 |
| fin de imagen (tope `0x800000`) | `0x5127f4` | `0x518eee` | +26362 |

Programa nuevo: `zctl.axe` AXE2, 4136 B (texto 1378 de 4096, datos 8, 2
páginas). ztest (`zona.axe`) cambió solo constantes.

## Qué NO se hizo

- d) IP por zona (arriba, con lo que haría falta).
- `halt` desde el shell de una zona en marcha: imposible mientras el shell
  espera dentro de `zone boot`; se hace con la syscall 32.
- Un programa por manifiesto; se lee de la raíz global, no de la raíz de la
  zona. Hasta 2 procesos por zona (como antes).
- El manifiesto se lee una vez en `create`; el estado de las zonas no
  sobrevive a un reinicio (la raíz sí queda en el disco).
- Sin prueba: códigos 52, 53, 54 (shell), 57, 58.
- No hay `zone clone` ni snapshot por zona: el clon es solo al crear
  (`base=`).

## Pedidos a Copihue · Lenguaje

Ninguno bloqueante: todo está en Copihue, sin `unsafe`, sin asm por fuera
y sin tocar el compilador. Una molestia, sin pedido formal: `zm_slug` y
`zm_state_name` son cadenas de `if` porque no usé (ni verifiqué que exista)
una tabla constante de cadenas indexable; con ella serían un arreglo.
