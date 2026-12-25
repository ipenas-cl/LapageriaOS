# Pedidos a Copihue

Lapageria rosea es el nombre científico del copihue; antes AtomicOS.

Compilador fijado en el Makefile: v0.45.52, commit
`d0befa304020b221c74d2904a754f7f24415c2cf` (PIN52). Hasta PIN52 el pin era v0.45.51, commit `08d74e862309b79610065f3531fc5ec95731a1a9` (PIN51). Hasta PIN51 el pin era v0.45.50,
commit `cc5652c1f74b06eebb34560b308d8f3afc17af78` (PIN50). Hasta PIN50 el pin era v0.45.47, commit `2fe96b56e598cf22156ccd65b377dfa706eb23ad` (PIN47). Hasta PIN47 el pin era v0.45.44,
commit `676307499c3db5d97347c2c25448efca2934e490` (PIN44). Hasta PIN44 el pin era v0.45.34,
commit
`bd1650abd8a710b4a2719677eb194a569e8ba5ff` (PIN34). Hasta PIN29 el pin era v0.45.29
(`5fefc56b7c84d6d36856468501250d60842c049c`). Hasta PIN28 el pin era v0.45.28
(`0979d384be46e1f5e8b991bf7bd313d5e5ef4176`). Hasta PIN27 el pin era v0.45.27 (`f79e56796008cd045e4b61e0cc2c5bac208f06e5`). `git -C build/copihue
rev-parse HEAD` después del `make` devolvió ese commit. Hasta PIN25 el pin era
v0.45.26 (`6dec2a9aa6d54ea7f6042b7315b4ee7af55de033`; antes, en ese mismo PR,
v0.45.25 (`d18750515ebfe87b8832cd8395c38ee05e6d136c`)). Hasta PIN24 el pin era
v0.45.24 (`40b815ea3513a5e2b1d4dc5f33441557d4142a10`). Hasta la etapa 4 el pin
era v0.45.19 (`b5b3dcc87a3f8e30d468533b4e7ea682f9238947`; PIN24 salta
v0.45.20–v0.45.23). Hasta EX-15 el pin era
v0.45.9 (`d934bc49af868b5f5e69c5f25d8cd6e89203daad`; la etapa 4 salta
v0.45.10–v0.45.18). Hasta EX-14 el pin era
v0.45.7 (`7c4e5f87a7611dab8f3fc9b2011f064521f32a74`; EX-15 salta v0.45.8).
Hasta EX-13b el pin era
v0.45.6 (`b3c5d39c3597e096db4d40d5dc64c3573927329c`); EX-13 saltó v0.45.2–v0.45.4.
Hasta EX-12 el pin era v0.45.1 (`d1a5fc392d5d3f1951d45d615cb7c6bca6d8607f`,
salta v0.45.0). Hasta EX-11
el pin era v0.44.7 (`53dfca74e0f0b2d5c091aefcee305419cb01394e`, trae
`--flat ADDR --pic`, que usa el cargador UEFI desde HR-04). Hasta EX-10 el pin
era v0.44.6 (`509746b53d2c79daf816532c8a30abec3b83757d`, trae `ms64 fn` para UEFI;
`efi_call*` sigue igual). Salta directo desde v0.44.4. Hasta EX-09 el pin era v0.44.4
(`dd708bc4854e0cfc9f2037c902c28b8501331211`). Hasta EX-08 el pin era
v0.44.3 (`ad9fd12372966073ecceea279c82e2b8b15a9262`). Hasta EX-07 el pin era v0.44.2
(`eaadb4472935a542979ebfbd2f7d3c7ebf719212`). En EX-05 el pin era v0.44.1
(`20c46c72ecec4d3190cf5c7ad8a534a259c92b7f`) y hasta EX-04 v0.42.5
(`ea898c6c2be6f1a1686cf06c5050c31e726ef177`); cada sección de más
abajo dice con qué versión se escribió.
Sin pedidos nuevos al subir desde v0.31.0: el kernel compila sin
cambios de código. RD-01 parte 2 (UDP completo, recv bloqueante) tampoco
pidió nada: `syscall fn` con 6 parámetros, `syscall(n, a1..a5)` en anillo
3, `sti()` / `hlt()` / `cli()` y las constantes de 64 bits alcanzaron.
Sin `asm()` nuevo. Una función de 7 parámetros (`udp_recv`; el séptimo es
el plazo) compila y la prueba de plazo la ejerce; `udp_park` usa globales
por prudencia, no porque haya fallado algo.

## PIN52 (pin v0.45.52)

Pin de Copihue v0.45.51 → v0.45.52 (`d0befa304020b221c74d2904a754f7f24415c2cf`),
en el PR 103, tras mergear `d659d66` (PR 105, ACPI-01). Sin errores ni avisos
de compilación y sin cambios de código. v0.45.52 quita los topes del mapa de
`--flat`, suma `$` al ensamblador propio, corrige la sección vacía de
`--flat --elf` y vuelve dinámicas las tablas de traits, métodos e `impl`.
Los binarios salen idénticos byte a byte a los de v0.45.51 sobre el mismo
árbol. No hay pedido nuevo a Copihue.

## PIN51 (pin v0.45.51)

Pin de Copihue v0.45.50 → v0.45.51 (`08d74e862309b79610065f3531fc5ec95731a1a9`),
sobre `f6aa112` (PR 104, FS-06), en el PR 103. Sin errores ni avisos de
compilación y sin cambios de código del kernel. v0.45.51 hace que `--flat`
emita `--sizes`, `--elf`, `--axe1` y `--axe2` desde el ensamblador propio,
sube las copias por clase genérica a 4096, valida los inicializadores
globales y acorta los mensajes de tipos de más de 128 niveles. Además se
corrige la carrera de `tests/qemu_smf01_test.sh` con `gasta` tras
`zone boot g bg` (2/2 `PASS: qemu_smf01_test` en local). No hay pedido nuevo
a Copihue.

## PIN50 (pin v0.45.50)

Pin de Copihue v0.45.47 → v0.45.50 (`cc5652c1f74b06eebb34560b308d8f3afc17af78`),
desde `6b062e0` (PR 100, HTTP-03; salta v0.45.48 y v0.45.49). Sin errores ni
avisos de compilación y sin cambios de código. Los binarios salen idénticos
byte a byte a los de v0.45.47 y los `-S` solo cambian la línea `; Generated
by Copihue ...`. Lo nuevo no alcanza al árbol: ningún nombre pasa de 95 bytes
ni ningún tipo escrito de 159 (181, 184; con corte el binario habría
cambiado), `boot.lap` y `stage2.lap` no nombran etiquetas sobre `0xFFFF` ni
en el código ni en `asm("...")` (183, ni error ni aviso) y no hay genéricos
anidados (186). Los `--flat` de 64 bits (programas de usuario en `0x400000`,
cargador UEFI con `--pic`) pasan al ensamblador propio con los mismos bytes;
el kernel sigue con `-S` + `nasm`, y `copihue --flat 0xFFFFFFFF80400000`
directo sobre `kernel.lap` también da el mismo `kernel.bin` (`cmp`). No hay
pedido nuevo a Copihue.

## PIN47 (pin v0.45.47)

Pin de Copihue v0.45.44 → v0.45.47 (`2fe96b56e598cf22156ccd65b377dfa706eb23ad`),
desde `5237a0a` (salta v0.45.45 y v0.45.46). Sin errores de compilación. El
`as u32` de PIN44 en `stage2.lap:277` se quita: desde v0.45.45 (hallazgo 168)
`cpuid()` es `u32` en bits 16/32 y `stage2.bin` sale igual con y sin el cast.
Cambios de código generado, ambos esperados: `1 << 29` en `stage2.lap:278`
se pliega a un `mov` (174, −31 B) y `cr3_root` (`paging.lap:81`) pasa de
`sar` a `shr` porque `read_cr3()` es `u64` en 64 bits (179). No hay pedido
nuevo a Copihue.

## PIN44 (pin v0.45.44)

Pin de Copihue v0.45.34 → v0.45.44 (`676307499c3db5d97347c2c25448efca2934e490`),
desde `44cfa71` (salta v0.45.35 a v0.45.43). v0.45.40 a v0.45.42 rechazaban 6
lecturas del acumulador en `boot.lap` y `stage2.lap` (`lodsb()`, `int(0x15)`,
`popfd()`); v0.45.44 lo corrige (hallazgos 163 a 166). Queda un rechazo del
hallazgo 159 (v0.45.43) en `stage2.lap:276`, corregido en el árbol con
`(cpuid(0x80000000) as u32) < 0x80000001`. No hay pedido nuevo a Copihue.

## PIN34 (pin v0.45.34)

Pin de Copihue v0.45.29 → v0.45.34 (`bd1650abd8a710b4a2719677eb194a569e8ba5ff`),
desde `a718acf` (salta v0.45.30 a v0.45.33). Sin errores de compilación nuevos
y sin cambios en el código generado: los binarios son idénticos byte a byte a
los de v0.45.29 y los `-S` solo cambian la línea `; Generated by Copihue ...`
y agregan `default abs` en `--flat` y `--freestanding`. Las reglas nuevas de
R3 y de escape del marco no alcanzan al árbol: ningún `.lap` de `src/`,
`tests/` ni `scripts/` usa `enum`. No hay pedido nuevo a Copihue.

## PIN29 (pin v0.45.29)

Pin de Copihue v0.45.28 → v0.45.29 (`5fefc56b7c84d6d36856468501250d60842c049c`),
desde `171a717`. Sin errores de compilación nuevos y sin cambios en el código
generado (los `-S` solo cambian la línea `; Generated by Copihue ...`). La regla
nueva, R3 por asignación (un enum que devuelve una llamada y queda guardado en
un local o en un campo de un struct local sin leerse en ningún camino antes de
sobrescribirse, quedar tapado o salir de su alcance), no alcanza al árbol:
ningún `.lap` de `src/`, `tests/` ni `scripts/` usa `enum`. La corrección del
hallazgo 113 (literal de arreglo sin tipo con `match` que ligan campos) tampoco:
no hay esa forma en el árbol, y los binarios son idénticos byte a byte a los de
v0.45.28. No hay pedido nuevo a Copihue.

## PIN28 (pin v0.45.28)

Pin de Copihue v0.45.27 → v0.45.28 (`0979d384be46e1f5e8b991bf7bd313d5e5ef4176`),
desde `97379fc`. Sin errores de compilación nuevos. **Cerrado en v0.45.28:** el
pedido de PIN24, *`--axe2` sin `.data` ni `.bss` escribe una cabecera con el
texto más largo que la imagen* (más abajo). v0.45.28 rellena la imagen con
ceros hasta completar las páginas de texto. Ejemplo mínimo: `text=14 data=0
bss=0 text_bytes=4096 image=4096 memsize=4096` (con v0.45.27, `image=14`),
archivo de 4128 bytes. `src/user/fwait.lap` ya no lleva el global de rodeo.
`image=` de `--sizes` ahora cuenta ese relleno; para el largo del código está
`text=`. Ningún `chksizes.sh` del árbol compara `image=` de un programa sin
datos salvo el de `fwait`, que ahora exige `image=4096`. No hay pedido nuevo a
Copihue.

## PIN27 (pin v0.45.27)

Pin de Copihue v0.45.26 → v0.45.27 (`f79e56796008cd045e4b61e0cc2c5bac208f06e5`),
desde `7299fbb`. Sin errores de compilación nuevos y sin cambios en el código
generado. De lo que v0.45.27 vuelve error: los `asm(...)` del árbol están solo
en funciones `naked`; `lgdt`/`lidt` son builtins (el `DescPtr` local de
`gdt_load` y de `idt_init` no está junto a un `asm(...)`); las restas de
direcciones son entre dos globales; las llamadas por puntero a función
(`ms64 fn` del cargador UEFI) pasan enteros. No hay pedido nuevo a Copihue.

## PIN25 (subida a v0.45.26)

PIN25, subida de v0.45.25 a v0.45.26 (`6dec2a9`) en el mismo PR. El árbol
compila sin cambios de código: ningún local pide más de 16 de alineación,
ningún `let` guarda un enum que nunca lee, ningún método devuelve un enum, y
las direcciones de `interrupt fn` y `syscall fn` se usan solo como número
(`set_gate`, `wrmsr`). El `-S` del kernel, `boot`, `stage2`, el cargador UEFI
y los programas de usuario es igual con v0.45.25 y v0.45.26 salvo la línea de
versión. Los `xmm`: v0.45.26 evita que una `syscall fn` o `interrupt fn`
escriba `xmm` en hosted `-O2`; en `--flat` no los escribía, y el kernel no
tiene ninguna instrucción `xmm`. No los pone en cero, así que anillo 3 recibe
sus propios `xmm` intactos: la prueba `regs` no se extiende a `xmm` (no hay
diferencia entre v0.45.25 y v0.45.26 que pueda fallar antes y pasar después).
Además el arranque no prende SSE (`CR4.OSFXSR`, bit 9): una instrucción `xmm`
en anillo 3 daría `#UD`.

## PIN25 (pin v0.45.25: registros limpios al volver de una syscall)

Sin errores de compilación nuevos en el árbol. El `-S` de `boot`, `stage2` y
los programas de usuario es igual con v0.45.24 y v0.45.25 salvo la línea
`; Generated by Copihue`. En el kernel cambian dos cosas:

- **Slots del marco en qwords enteros** (hallazgo 7 de Copihue): en
  `gdt_load` y `idt_init`, el local `gdtr`/`idtr: DescPtr` (10 bytes) pasa de
  `rbp-26` a `rbp-32`. Cada función escribe `limit` y `base` y hace `lgdt` /
  `lidt` por la dirección de ese mismo local, y no hay locales después, así
  que no cambia lo que se carga.
- **Epílogo de `syscall fn`** (hallazgo 104): seis `xor` antes de `sysret`
  (`rbx`, `rsi`, `rdi`, `r8`, `r9`, `r10`). En una `syscall fn` de dos
  valores, como `sys_user`, `rdx` no se pone en cero ahí: es el segundo valor
  que devuelve el kernel (0, o en wait el código / `WAIT_NOCODE`).

Con v0.45.24 anillo 3 recibía, tras una syscall, lo que el cuerpo dejó en
esos registros. Medido con `regs` (`src/user/regs.lap`): el centinela que el
programa puso en `rdi` volvía en `rsi` (el prólogo de `sys_user` mueve los
argumentos), los de `r10` y `r8` volvían en `r10` y `r8`, y en wait(99) `rdi`
volvía con `0x6ff20`, una dirección de la pila de syscall, y `rsi` con -62.
Con v0.45.25 todos vuelven en 0.

## PIN24 (pin v0.45.24: retorno doble de syscall)

Sin errores de compilación nuevos en el árbol y sin cambios en el código
generado: el `-S` de `boot`, `stage2`, el kernel y los 24 programas de usuario
es igual con v0.45.19 y v0.45.24 salvo la línea `; Generated by Copihue`.
Las reglas nuevas de 0.45.20–0.45.23 (escape de direcciones del marco) no
encontraron nada en el árbol, y ninguna función se llama `syscall2` ni llama
directo a una `syscall fn`.

Se cierra el pedido de la etapa 4 (**dos valores de vuelta de una syscall**):
v0.45.24 trae `let (a, b) = syscall2(nr, ...)` en anillo 3 y `syscall fn ... ->
(i64, i64)` con `return (a, b);` en el kernel. La syscall 31 (wait) lo usa
desde PIN24 (`docs/exec.md`): `sys_user` devuelve `(rax, rdx)` y `fork`/`fwait`
leen `let (pid, code) = syscall2(31, pid, flags);`. El epílogo de `sys_user`
sigue siendo `leave` / `pop r11` / `pop rcx` / `pop rsp` / `sysret`, con `rdx`
puesto antes.

Pedido nuevo (no es de v0.45.24; v0.45.19 hace lo mismo). *CERRADO en v0.45.28 (PIN28): la imagen se rellena con ceros hasta la página de texto; el rodeo de `fwait` se quitó.*:

- **`--axe2` sin `.data` ni `.bss` escribe una cabecera con el texto más largo
  que la imagen.** Ejemplo mínimo:

      naked fn _start() {
          rax = 5;
          rdi = 0;
          syscall();
          hlt();
      }

  `copihue --flat 0x400000 --axe2 --sizes -o n.axe n.lap` da `text=14 data=0
  bss=0 text_bytes=4096 image=14 memsize=4096`, y la cabecera dice imagen 14
  (`0e 00 00 00`) y texto 4096 (`00 10 00 00`). El kernel (`exec_hdr`) y
  `mkaxe.sh -a` rechazan un texto más largo que la imagen (`mkaxe: texto de
  4096 con imagen de 14`). Lo esperado: texto = imagen redondeada a página y
  la imagen rellenada con ceros hasta ahí (como hace el kernel con `atk2w`), o
  un error de compilación que lo diga. Rodeo en `src/user/fwait.lap`: el pid
  del hijo va en un global con valor (`let child: i64 = 0;`), que pone una
  página de datos.

## Etapa 4 (pin v0.45.19: lecturas angostas al ancho del tipo)

Sin errores de compilación nuevos en el árbol (kernel, `boot.lap`,
`stage2.lap`, `loader.lap`, los programas de usuario). Lo que cambia en el
código generado, comparado con `-S` contra v0.45.9:

- `*p` con `p: *u16` / `*u8` lee 2 / 1 bytes (`movzx`); antes leía 4 / 8 y
  recortaba después, o no recortaba. En `stage2` (lecturas de `kern_packet` y
  `kern_cap`) el resultado es el mismo: se recortaba a 16 bits enseguida. En
  `atk2` (modo 111) y `ataque` (modo 97) es la lectura a propósito de `1 << 63`:
  sigue siendo #GP. En `traza` es `emit(*(buf + i))`: antes pasaba 8 bytes en
  `rdi` y el kernel tomaba `& 255`; ahora pasa el byte. Las pruebas no cambian.
- Se quitan `movzx rax, al` / `mov eax, eax` después de `& 255` /
  `& 0xFFFFFFFF` (redundantes) y, en `parcpu`, después de `u8 - 48`: ahí la
  resta ya no se recorta a 8 bits. Con dígitos da lo mismo; el fuente ahora
  ensancha antes de restar, `(*(p) as i64) - 48`, para que la intención no
  dependa de la versión (sale el mismo binario).

Ver `RESUMEN.md` de la etapa 4 para el pedido de lenguaje que salió de fork.

## EX-15 (pin v0.45.9: `const` antes de su declaración, trap `ud2`)

Sin pedidos nuevos. Se cierran dos de antes:

- **El trap de límites de `--checked` en freestanding (pedido de EX-14,
  abajo): cerrado por v0.45.9 (hallazgo 53).** En `--freestanding`, `--flat`,
  `--boot` y `--pe-efi` cada etiqueta de trap es un `ud2`, sin texto ni
  `syscall`. Con el ejemplo de abajo, `copihue --flat 0x400000 --checked -S`
  emite en `.Lbounds_error_0` solo `ud2` (con v0.45.7, dos `syscall`).
  Comprobado en QEMU con `src/user/chk.lap` (el único programa del árbol con
  `--checked`, un AXE2 de anillo 3): `exec chk` muere con `exception: vector 6
  #UD invalid opcode rip=0x0000000000400...` y `user killed pid=1 vec=6`, y en
  ese RIP de `build/chk.axe` está `0F 0B` (`tests/qemu_axe2_test.sh`, 2c). El
  kernel sigue sin `--checked`: sus índices variables siguen acotados a mano.
- **Una `const` usada antes de su declaración (rodeo de VM-01 / EX-14):
  cerrado por v0.45.9 (hallazgo 51).** `pmm_test_high` usa `MAP_OK` de
  `paging.lap`, que se importa después de `pmm.lap`; con v0.45.7 eso daba `use
  of undeclared variable 'MAP_OK'` y la función tuvo que vivir en `paging.lap`.
  Volvió a `pmm.lap`.

v0.45.8 y v0.45.9 vuelven error de compilación varias cosas (índice constante
fuera de rango en la lectura o `&a[i]` de un local, `[T; 0]`, una función, un
global, un `for` o un `match` con el nombre de una `const`) y comprueban el
índice de un literal de cadena en todos los modos, con trap `ud2`. Nada de eso
está en el árbol: todo compila sin cambios y los binarios de antes de EX-15
salen idénticos byte a byte a los de v0.45.7.

## EX-14 (pin v0.45.7: store en arreglo local, índice sobre struct)

v0.45.7 compara el índice de `a[i] = v` sobre un arreglo local (de enteros o
punteros) y vuelve error dos cosas: un índice constante fuera de rango en ese
store (`index 4 is out of range for a of type [i64; 4]; the valid indices are 0
to 3`) e indexar un struct que no es arreglo (`cannot index 'p': it is a P, not
an array or a pointer`). Todo el `.lap` del árbol compila sin cambios de código.
La comprobación en tiempo de ejecución solo se emite en hosted o con
`--checked`; el árbol compila todo con `--flat`/`--boot` sin `--checked`, así
que `kernel.bin`, `stage2.bin`, `boot.bin`, el cargador UEFI y los programas de
usuario salen idénticos byte a byte a los de v0.45.6 (el `kernel.asm` difiere
solo en la línea `; Generated by Copihue 0.45.7`).

Pedido nuevo (prioridad baja, el árbol hoy no lo necesita): **un trap de
límites que sirva en freestanding.** Con `--checked` el trap es la secuencia de
Linux (`write(2, "Array bounds error\n")` y `exit(1)` por `syscall`). En el
kernel (anillo 0) ese `syscall` no tiene sentido, y en un programa de usuario de
LapageriaOS los números 1 y 60 son otras llamadas. Por eso `--checked` no se
puede usar en este árbol. Ejemplo mínimo:

```copihue
fn f(i: i64) -> i64 {
    let a: [i64; 4];
    a[i] = 5;          // con --flat --checked: cmp + js/jge a .Lbounds_error_N
    return a[0];
}
fn _start() -> i64 { return f(1); }
```

`copihue --flat 0x400000 --checked -S` emite en `.Lbounds_error_0` `mov rax, 1;
syscall; mov rax, 60; syscall`. Se pide que en `--freestanding`/`--flat`/`--boot`
el trap sea `ud2` (o una llamada a una función que el programa declare, p. ej.
`bounds_fail`), así el kernel recibe un `#UD` con RIP en el acceso. Mientras
tanto, los índices variables del árbol siguen acotados a mano (ver EX-13).

## EX-13 (pin v0.45.5: límites y copia de structs, escape del frame)

Sin pedidos nuevos. v0.45.2–v0.45.5 vuelven error de compilación: pasar a un
parámetro `P` un struct de otro tipo, un entero o un `*P` (y un `P` a un `*P` sin
`&`); inicializar o asignar un `P` con algo que no es `P`; un índice constante
fuera de rango en un campo `[T; N]`; `let u = *pp` / `= s` / `= a[i]` / `= h.p`
sin tipo cuando el valor es un struct; y devolver una dirección del frame
(`&local`, `&x.f`, `&x[i]`, `&P{}`). Todo el `.lap` del árbol (kernel, arranque,
cargador UEFI, programas de usuario y `tests/copihue`) compila sin errores con
v0.45.5. No hay `return &...` en el árbol; el único `= &nombre` es
`&idle_loop` (dirección de función).

Lo que cambió fue el tamaño. Con v0.45.5 cada `idt[n].campo = v` y
`tr_ring[slot].campo = v` (arreglo global de structs) emite unos 4 bytes más que
con v0.45.1: 14 escrituras, +56 bytes, y el texto del kernel pasaba de `0x80000`
(terminaba en `0x80031`; el `align 4096` agregaba 4 KiB y `stage2_big_test` se
quedaba sin trozo de 64 KiB que comparar). `set_gate` (idt.lap) y `trace_hit_z`
(trace.lap) toman ahora `&idt[n]` / `&tr_ring[slot]` una vez y escriben los
campos con `->`. El texto termina en `0x7FF42`: 190 bytes de margen (antes 7).
`kernel.bin` sigue en 535886 bytes.

Sigue abierto (no se pide nada): el índice de un arreglo **global** de structs no
se comprueba en freestanding (en el asm de `set_gate` no hay comparación ni trap,
ni con `idt[n].campo` ni con `&idt[n]`). Los índices del árbol están acotados a
mano: `slot = tr_head & 63`, y `set_gate` solo se llama con vectores `< 48`. El
escape de una dirección del frame por un global, un campo, `*p` o una llamada
todavía no se detecta.

## EX-12 (pin v0.45.1: structs por valor, `str`/`[]T` como campo)

Sin pedidos nuevos. v0.45.1 vuelve error de compilación `P{...}.x`,
`let p: P = Q{...}`, un literal de struct como argumento en `naked fn` o en
`bits 16`/`bits 32`, `gb->ptr[i]` con un puntero global, `&x[i]` sobre algo que
no es arreglo ni puntero y un literal de arreglo con más valores que elementos o
fuera de un `let`. Se revisó todo el `.lap` del árbol (kernel, arranque, cargador
UEFI, programas de usuario y `tests/copihue`): no hay literales de struct, no hay
`->campo[i]`, los literales de arreglo son `let` globales con tantos valores como
elementos y todos los `&x[i]` caen sobre arreglos o punteros. Todo compila sin
cambios de código; `kernel.bin` y `stage2.bin` salen idénticos byte a byte a los
de v0.44.7.

Sigue abierto en el lenguaje (no se pide nada porque el árbol no lo usa): en un
arreglo **local** de structs un índice fuera de rango todavía no atrapa, y
`ps[i].y = v` no comprueba límites en hosted. Los tres arreglos de structs del
kernel (`zone_name`, `idt`, `tr_ring`) son globales. Regla para código nuevo:
no declarar arreglos locales de structs indexados con un valor dinámico sin
comprobar el índice antes.

## EX-09 (pin v0.44.4: store por llamada y error en no-lvalue)

**CERRADO, integrado en EX-09: `f(x)[0] = v` (HR-01 punto 1).** Era el pedido
ABIERTO de prioridad alta de EX-08 y HR-02. Con v0.44.4:

- `mem(off)[0] = v` y `*mem(off) = v` con `fn mem(off: i64) -> *volatile u32`
  emiten `mov dword [rbx], eax  ; volatile` (store volatile al ancho del
  pointee), después de llamar a `mem`.
- Asignar a un no-lvalue (`f(1) = 5`) es error de compilación con archivo y
  línea: `nolvalue.lap:8:5: error: the assignment target is not assignable: the
  result of a call`.
- `p.x = a+b`, `arr[i] = …` y `*p = …` con operandos angostos ya no truncan al
  destino de 64 bits (no se probó aparte aquí; el kernel compila y pasa
  `make qemu-test`).
- Un valor ancho asignado a un destino `u32` pide `as u32` explícito (`expected
  u32, found i64`); `ahci.lap` lo escribe así.

`make copihue-gaps-test` (`tests/copihue_gaps_test.sh`, fixtures
`tests/copihue/storevol.lap` y `nolvalue.lap`) ya no informa un pedido abierto:
falla si el store vuelve a descartarse o si el no-lvalue compila. No quedó
ningún pedido abierto de prioridad alta. El resto de HR-01 (puntos 2 a 6) sigue
abierto sin cambios.

Rodeos: `ahci_mw(off, v)` de `ahci.lap` existía solo por este bug y se
reemplazó por `ahci_m(off)[0] = v` (más corto y sin función intermedia que
devuelve 0). El cargador UEFI (`src/uefi/loader.lap`) mantiene sus punteros
locales: ahí no son un rodeo del bug sino el estilo de un búfer que se indexa
varias veces, y no se tocó para no mover el PE sin necesidad.

## EX-08 (pin v0.44.3: `--axe1`, `const`, `align(4096) let`)

**CERRADOS, integrados y probados** (pedidos de EX-07, puntos 1 a 3):

- **`--axe1`.** `zatk` (`src/user/ataque.lap`) sale ahora de
  `copihue --flat 0x400000 --axe1 --sizes`: 16 bytes de cabecera, tamaño de
  imagen, entrada. El archivo es **byte por byte igual** al que armaba
  `mkaxe.sh` a mano (2288 bytes: 16 + 2272, entrada `0x400000`; `cmp` contra el
  de antes). `mkaxe.sh -a` ahora acepta AXE1 y AXE2 (el magic decide), valida
  la cabecera y deja el `.lap`. La entrada y la E/S (`0x401000`) calzan con lo
  que espera el kernel: no hubo desajuste. Los 16 ataques de AXE1 y los 4 de la guarda, incluido
  `zatk y` (marco de 8 KiB, sondeo de pila, `0x40Exxx`), pasan con el archivo
  del compilador. Los demás AXE1 (hola, zona, par, udp, tcp…) siguen por
  `mkaxe.sh` a mano: se pasó uno, no todos.
- **`const`.** `const N = 8;` sirve como largo de `[T; N]` en globales y
  locales, en los topes de `while` y como dirección (`const DATA = 0x401000;`
  en `as *u8`). Sin problemas en `src/user/cal.lap`. Las constantes de dirección
  de `ataque.lap`, `atk2.lap` y demás **no** se migraron todavía.
- **`align(4096) let`.** En `--axe2`, `cal.lap` tiene `align(4096) let tab` (con
  valor) y `align(4096) let zbuf` (bss). `--sizes` da `data_at=0x401000` y
  `bss_at=0x402000` (el Makefile lo exige con `chksizes.sh`) y `exec cal`, en
  QEMU, lee y escribe `tab` y `zbuf` por nombre y por dirección: `cal ok`, 9
  páginas devueltas. El layout es el documentado. `pag2` y `atk2` no se
  tocaron: siguen con el largo del último `let` ajustado a mano (12 + 4084;
  20 + 8172).

**Cosas que no se probaron o que no cuadran:**

1. **AXE1 con `let` globales.** La cabecera AXE1 no separa texto y datos y el
   kernel carga la imagen como una sola página de código (por lo que dice docs/exec.md; no se miró de nuevo el mapa). `--axe1` los acepta
   mientras quepan en una página; un `let` con valor podría quedar en una página de
   solo lectura y uno sin valor, fuera de la imagen (hipótesis, no se probó); `zatk` no
   tiene globales y el Makefile exige `data=0 bss=0`. Se pide que `--axe1`
   rechace `let` globales (o que el kernel los trate como `AXE2`).
2. **`align(4096) let` en `--axe1`** no cabe en la página (lo dice la
   documentación de Copihue, error `--axe1: the image is ...`); no se probó
   aquí.
3. **`align(4096) let` en el kernel** (`--flat 0xFFFFFFFF80400000`): no se
   probó; la alineación depende de que la dirección de carga sea múltiplo de
   4096 y el kernel no usa `align` hoy.
4. **`const` en el kernel** (`ATA_PIT_PERIOD`, topes de `parcpu`, etc.): sin
   migrar. Es trabajo de otra tarea, no un fallo de v0.44.3.

**(Histórico; CERRADO en EX-09, v0.44.4: ver arriba.) `f(x)[0] = v` se descartaba sin aviso** (HR-01 punto 1).
Confirmado en v0.44.3 con `make copihue-gaps-test`
(`tests/copihue_gaps_test.sh`, `tests/copihue/storecall.lap`). Con
`fn mem(off: i64) -> *u32` y `fn poke() { mem(8)[0] = 5; }` el compilador no da
error ni aviso y el asm de `poke` es solo `mov rax, 5` / `push rax` / `xor rax,
rax`: ni siquiera llama a `mem`, y no hay store. Un driver que escribe así deja
el hardware sin comando y sin diagnóstico. Se pide error de compilación o que
emita el store. El resto de HR-01 (puntos 2 a 6) sigue abierto sin cambios.

Siguen abiertos de EX-07: el costo de embeber programas en el kernel (el
kernel pasó de 523044 a 531240 bytes por `cal`), el `hint: use 'as u8'` y el
aviso de nasm 3.x.

## HR-03 (AHCI detrás de blk), con Copihue v0.44.4

El pin no cambia y no se parchó el lenguaje. Esta tajada es Copihue sin
sorpresas: `blk.lap`, `fs.lap`, `shell.lap` y dos pruebas compilaron a la primera
(arreglos globales, `else if`, funciones que devuelven `*u8`, `put_int`). **No
apareció ningún hueco nuevo del compilador** y no se cerró ninguno: los pedidos
abiertos de HR-01 (puntos 2 a 6) y de HR-02 siguen como están. Lo que queda de
HR-03 (puerto AHCI elegible, multi-sector, IRQ, GOP) es de LapageriaOS, no de
Copihue; ver `docs/hr03-ahci-blk.md`.

## HR-02 (cargador UEFI y AHCI con escritura), con Copihue v0.44.3

El pin no cambia y no se parchó el lenguaje. `f(x)[0] = v` **seguía ABIERTO**
entonces (HR-01 punto 1; CERRADO en EX-09): `ahci_cmd` y el cargador usan punteros locales (`let p: *u32 =
…; p[0] = v;`). Los pedidos 3 a 5 de HR-01 (salida PE/EFI, ABI MS x64, datos
relativos a RIP en `--flat`) siguen abiertos y siguen siendo el rodeo de HR-01:
`pe.asm` empaqueta y los `naked fn` hacen de puente. Lo nuevo que apareció:

1. **ABI MS x64 con más de 4 argumentos.** `efi_call(fp, a, b, c, d, e)` es un
   `naked fn` que mueve SysV → MS y pasa el quinto argumento en `[rsp+32]`
   (`OpenVolume`, `Open`, `GetMemoryMap` y `AllocatePages` lo necesitan). Si
   aparece `extern "ms64"` / `efi fn` (HR-01 punto 4) tiene que cubrir los
   argumentos de pila, no solo `rcx, rdx, r8, r9`.
2. **Dirección de un bloque `data` desde código Copihue.** En `--flat` no hay
   forma de escribir `&bloque` de modo que salga `lea reg, [rel bloque]`. Se
   rodeó con un `naked fn` de una línea por símbolo (`efi_guid_lip`,
   `efi_guid_sfs`, `efi_name_kernel`, `efi_tramp_addr`…) y con una tabla de cadenas
   recorrida en asm (`efi_str(n)`). No se probó `&bloque` en un `--flat` PIC; este
   pedido es el de HR-01 punto 5 visto desde el otro lado.
3. **Un bloque de código con tamaño.** El trampolín que corre con las tablas de
   páginas nuevas se copia a `0x7000` (el PE no está mapeado allí). Hoy es un
   `naked fn` con una sola cadena `asm("…; …")` de unas 25 instrucciones: `;`
   separa instrucciones (no hay comentarios dentro), las etiquetas van dentro
   de la cadena, la GDT son `dq` en la misma cadena y el tamaño sale de una
   etiqueta final (`lea rax, [rel efi_tramp_end]`). Se pide `asm` de varias
   líneas o un `sizeof(fn)` / atributo para el final de una función `naked`, y una
   forma de decir «este código se enlaza para correr en 0x7000 pero vive aquí».
4. **Parámetros de salida de un servicio** (`HandleProtocol(h, guid, &x)`).
   No se probó `&local`: el cargador usa un bloque de 512 bytes reservado en
   `_start` (`sub rsp, 552`) que se pasa como `sa` y se indexa como `*i64`. Si
   `&local` funciona en `--flat` y no se usa, el rodeo sobra; falta confirmarlo.
5. **Cada función reserva un marco de 64 a 96 bytes** (`__frame_*`), también las de
   dos líneas como `efi_putc`. No estorba (el cargador pesa 5858 bytes), pero
   cuenta para quien quiera un cargador de una página.

Todo lo demás compiló a la primera: el `asm()` de los `naked fn` con etiquetas
internas, `*u64` / `*u32` / `*u16` como punteros de E/S, 6 argumentos en
`efi_call`, `0 - 1` como `0xFFFFFFFFFFFFFFFF`. El cargador se probó solo en
QEMU + OVMF.

## HR-01 (UEFI y AHCI), con Copihue v0.44.2

El pin no cambia. Todo **ABIERTO**; HR-01 no cerró ningún pedido anterior.

1. **`f(x)[0] = v` se descarta sin aviso.** Asignar al índice del resultado de una
   llamada (`fn mem(off: i64) -> *volatile u32`; `mem(8)[0] = 5;`) compila sin
   error ni advertencia, pero el asm solo evalúa el valor y no emite el store.
   Costó una sesión de depuración en `ahci.lap`: el comando nunca se escribía en
   la tabla de comandos y el controlador no hacía nada. Se pide error de
   compilación (o que emita el store). Hoy `ahci.lap` usa un puntero local en
   `ahci_mw`.
2. **Inicializador de global que no es un literal.** `let ahci_port: i64 = 0 - 1;`
   compila en Copihue y falla en nasm con ``symbol `ahci_port' not defined``. Se
   pide un error de Copihue en la línea del `let`, o que acepte la constante.
3. **Salida PE32+ / EFI.** No hay forma de producir una aplicación EFI. El stub
   UEFI se compila con `--flat 0x1000` y `src/uefi/pe.asm` (nasm) le pone las
   cabeceras. Se pide algo como `--pe-efi` (subsistema 10, entry, `.reloc`).
4. **ABI Microsoft x64 para llamar al firmware.** Se hizo con tres `naked fn` y
   `asm()` (`efi_call2`, `efi_call4`, `_start`). Se pide `extern "ms64"` /
   `efi fn`: `rcx`, `rdx`, `r8`, `r9`, sombra de 32 bytes y pila alineada a 16.
5. **Datos relativos a RIP en `--flat`.** Las globales y las cadenas de Copihue se
   direccionan en absoluto, así que el stub no puede usarlas y se alcanza `data`
   con `lea reg, [rel etiqueta]` desde `asm()`. Se pide un modo `--pic` para
   `--flat`.
6. Sigue el aviso de nasm 3.x (`implicit DEFAULT ABS`) de EX-07.

## EX-07 (marco ≥ 4 KiB en AXE1), con Copihue v0.44.2

**Sondeo de pila en un AXE1: CERRADO, probado.** `zatk` modo `y` (`let b: [u8;
8192]`, compilado con `--flat 0x400000`, sin `--axe2`) muere con `vec=14 err=0x4
addr=0x40Exxx`, en la guarda de la pila AXE1, sin tocar el cuerpo; el prólogo
con sondeo sale también en un `--flat` plano. `tests/qemu_atk1_test.sh` lo exige.

**Siguen ABIERTOS** (EX-07 no cerró ninguno; no hubo pedidos nuevos):

1. **`--axe1`.** `--axe2` solo escribe AXE2; un programa de una página sigue
   por `scripts/mkaxe.sh` (16 bytes de cabecera, tope de 4080 bytes). Se pide
   que el compilador arme el AXE1 (magic, tamaño, entrada).
2. **`const`.** No existe; las constantes de dirección (`0x401800`, `0x40E000`…)
   se repiten como literales en `ataque.lap`, `atk2.lap` y demás.
3. **Ubicar un `let`** (`align(4096)` para un `let` o para `.data` / `.bss`). Hoy
   se ajusta a mano el largo del último `let` (`pag2`: 12 + 4084; `atk2`: 20 + 8172).
4. **Costo de embeber** programas en el kernel (5 a 6 bytes de kernel por byte
   de programa no nulo).
5. Los de EX-04/EX-05 que siguen: `hint: use 'as u8'` en el error de estrechamiento
   y el aviso de nasm 3.x (`implicit DEFAULT ABS`, que se ve en cada `make`).

## EX-06 (sondeo de pila), con Copihue v0.44.2

**CERRADO por v0.44.2: sondeo de pila / stack probing (pedido de EX-03, repetido
en EX-04 y EX-05).** Un prólogo con marco N ≥ 4096 toca cada página: tras `push
rbp` / `mov rbp, rsp` hace `mov r11, N` y en bucle `sub rsp, 4096` + `or qword
[rsp], 0` + `sub r11, 4096` + `cmp` / `ja`; al final `sub rsp, r11` + `or qword
[rsp], 0`. Los marcos de menos de 4096 quedan igual y la ABI no cambia (`r11`
es el contador). Se probó en este repositorio, no solo se leyó la nota de la
versión: `atk2 y` (`let b: [u8; 8192]`) antes saltaba la guarda y caía en la
E/S y ahora muere en `0x411xxx` (`vec=14 err=0x4`) sin que corra el cuerpo;
`tests/qemu_axe2_test.sh` lo exige (antes lo informaba). Kernel y programas de
usuario se recompilaron con v0.44.2 y `make qemu-test` sigue verde.

Sin pedidos nuevos del sondeo. El marco ≥ 4096 en un AXE1 se probó en EX-07 (arriba).

## EX-05 (AXE2 desde el compilador, align(N), guardas en demos), con Copihue v0.44.1

**Cerrados por v0.44.1** (se probaron en este repositorio, no solo se leyó el
changelog):

- `align(N) fn` (pedido 2 de EX-01 y 2 de EX-02). `pag2.lap` tiene
  `align(4096) naked fn where()` y corre en `0x401000`: la devuelve
  `lea rax, [rel $]` y `exec pag2` exige esa dirección. Se probó con `naked fn`
  y `asm("...")`; con `fn` normal y `--flat` no se probó.
- AXE2 con texto, datos y bss (pedido 1 de EX-01 y 1 de EX-02):
  `copihue --flat 0x400000 --axe2 --sizes` entrega el archivo entero.
  `pag2` y `atk2` ya no arman páginas con `printf` y `dd`: los `let` con valor
  van a datos y los `let` sin valor a bss. `--sizes` imprimió, para `pag2`,
  `text=4521 data=12 bss=4084 text_bytes=8192 image=8204 memsize=12288
  entry=0x400000` y `scripts/chksizes.sh` lo compara en cada `make`. El campo
  entry sale como la VA absoluta de `_start`, `0x400000` (lo confirmó el
  equipo del lenguaje, según el encargo de EX-05); `mkaxe.sh -a` lo exige dentro del texto.

**Sigue abierto:**

1. **Costo de embeber en el kernel** (pedido 3 de EX-02 y OB-03, sin cambios).
   Pasar `pag2` y `atk2` al compilador subió `kernel.bin` de 493621 a 510005
   bytes (+16384): `pag2` quedó con 1136 escrituras y `atk2` con 795, unos 5 a 6
   bytes de kernel por byte de programa no nulo.
2. **`--axe2` solo escribe AXE2.** Un programa de una página sigue por
   `mkaxe.sh` (AXE1, 16 bytes de cabecera), porque con `--axe2` saldría con la
   E/S en `0x410000`, y los programas existentes direccionan `0x401000`. Pedido
   menor: un `--axe1` (magic, tamaño, entrada de 16 bytes) para que `mkaxe.sh`
   no tenga que armarlo.
3. **Sin control de dónde cae un `let`.** Los datos empiezan en la página
   siguiente al texto y la bss pegada a los datos; para que la bss ocupe su
   propia página o los datos lleguen a un múltiplo de 4096 hay que ajustar a
   mano el largo del último `let` (`pag2`: 12 bytes de datos y un arreglo de
   4084 para cerrar la página; `atk2`: 20 y 8172). Se pide `align(4096)` para
   un `let` (o para `.data`/`.bss`). No se probó un inicializador corto
   (`let a: [u8; 4096] = [1, 2]`) ni `[0; 4096]`: `atk2.lap` escribe el `ret`
   y `ATK2` en un arreglo de 20 bytes para no depender de eso.
4. **El AXE2 de `--axe2` redondea el texto a páginas** (`text_bytes=8192`) y el
   de `mkaxe.sh` no (`texto` = bytes reales). Al kernel le da igual (redondea),
   pero `atk2w` dejó de poder derivarse del `atk2` del compilador solo cambiando
   `text`: la imagen es de 4116 bytes y hace falta estirarla a 8192 con ceros
   (`exec_plant_axe2`).
5. **Aviso de nasm 3.x** en cada compilación `--flat` (`implicit DEFAULT ABS is
   deprecated`, línea del asm generado). No rompe nada; se arregla emitiendo
   `default abs` o `default rel` al principio.
6. **Lo de EX-04 sigue igual:** sin `const` y el `hint` del `as u8`. El sondeo
   de pila quedó *CERRADO en v0.44.2 (EX-06)*.

Nada del lenguaje obligó a un parche externo: los programas de usuario, el
kernel y los arreglos son Copihue; el Makefile y las pruebas son `make`, `sh`,
`bash` y `awk`. Para las guardas de las demos (`build_proc_g`, `guard_probe`,
un `naked fn` con `while (1) { push(0); }`) no hizo falta nada nuevo.

## EX-04 (guarda de pila de un AXE1, prueba de retransmisión rápida), con Copihue v0.42.5

Compiló todo sin `asm()` nuevo: la recursión sin fin (`deep`), `rsp = rdi;` y
`push(0);` en un `naked fn` (como en `atk2`), y un global declarado después de
la función que lo usa. Lo que apareció y lo que se pide:

1. **Estrechamiento implícito en un store a `*u8`.** `q[0] = v;` con `q: *u8`
   y `v: i64` da `expected u8, found i64`, pero `*(0x401C00 as *u8) = 0;` con una
   constante compila. Se resolvió con `q[0] = v as u8;`, sin pedido de cambio de
   semántica; solo que el mensaje no dice que el `as u8` es la salida. Un
   `hint: use 'as u8'` en el error bastaría.
2. **Sondeo de pila** *(CERRADO en v0.44.2, EX-06; ver arriba)*. La guarda de un AXE1
   cubre la recursión y los `push` y no un marco local de más de 4096 bytes. No
   se probó `atk` con un arreglo grande en un AXE1 porque el resultado es el del
   AXE2 (`atk2` modo `y`).

Nada del lenguaje obligó a un parche externo: los programas de usuario
(`tcpsnd`, `ataque`) y el kernel son Copihue y las pruebas son `bash` y `awk`.

## EX-03 (página de guarda de la pila), con Copihue v0.42.5

`rsp = rdi;` y `push(0);` dentro de un `naked fn`, y un arreglo local
`[u8; 8192]` compilaron a la primera, sin `asm()`. Un pedido:

1. **Sondeo de pila para marcos de más de una página.** *CERRADO en v0.44.2
   (EX-06).* Un `let b: [u8; 8192]`
   baja `rsp` ocho mil bytes de una vez y no toca las páginas intermedias, así
   que una guarda de una página no lo detiene (`atk2` modo `y`, ver
   docs/exec.md). Hace falta que el prólogo toque una palabra por página al
   reservar un marco de 4096 bytes o más (como `-fstack-clash-protection` o
   `__chkstk`), o una advertencia en tiempo de compilación para marcos así. Sin
   eso la guarda cubre la recursión y los `push`, no los arreglos grandes.

## FS-04 (espera ATA por ticks, `fs rm -r` con guardas, cuota de CPU), con Copihue v0.42.5

Sin pedidos que bloqueen nada; `read_rflags()` (para saber si IF está
prendido antes de un `hlt`) compiló a la primera. Dos puntos:

1. **Sin `const` / constantes con nombre.** Los valores del driver ATA (tope de
   500 ticks, ventana de 20 ticks de la cuota) están como literales repetidos,
   igual que en FS-03. Sigue valiendo el pedido de RD-03.
2. **Sin optimización de bucles ni de locales.** Un bucle de tres líneas
   (`par.lap`, modo `h`) cuesta unos 120 bytes de código; `par` queda en 4052
   bytes de los 4080 que admite `mkaxe.sh`. Un modo nuevo en `par` ya no cabe:
   haría falta otro programa o un `.axe` de más de una página.

## FS-03 (migración v1 a v2, `fs snap rm`, `fs rm -r`), con Copihue v0.42.5

Sin pedidos nuevos y sin contornos: `fs_migrate`, `fs_snap_remove` y
`fs_remove_tree` compilaron a la primera con v0.42.5 y sin `asm()`. Se
usaron `packed struct`, punteros `*u32` indexables (`mg_u32` lee una palabra
de 32 bits en un desplazamiento cualquiera) y arreglos globales de `i64`. Dos
cosas que no se probaron y se evitaron por prudencia, no por un fallo
comprobado: no se usó `break` dentro de los `while` (se usan banderas, como
el resto de `fs.lap`), y los arreglos globales de la migración (`mg_fbl` de
512 `i64`, `mg_fsz`, etc.) son literales repetidos (64 y 8) en vez de una
constante con nombre; el pedido de RD-03 sobre `const N` sigue valiendo.

## Pedidos de RD-02 (TCP), con Copihue v0.34.1

El kernel de TCP compila sin `asm()` nuevo. `syscall fn` de 6 parámetros,
`interrupt fn`, `sti()`/`hlt()`/`cli()`, `inb`/`outb`, `packed struct`,
`*u32`/`*i64` como punteros indexables y las constantes de 64 bits
alcanzaron. Dos cosas que faltan o duelen:

1. **Sin `rdtsc` ni `rdrand`.** El ISN aleatorio se siembra con el contador
   del canal 0 del PIT (`outb(0x43, 0)` + dos `inb(0x40)`), los ticks, el
   segundero del CMOS y la MAC. Un `rdtsc()` (y `rdrand()` donde exista)
   daría mejor entropía. `qemu64` no tiene `rdrand`, así que aquí sólo
   serviría `rdtsc`.
2. **Una asignación por byte cuesta ≈ 20 bytes de kernel (unas 7 líneas de ensamblador).** `p[i] = n;` pasa por
   `push`/`pop` y `imul` del índice; las imágenes de usuario embebidas
   (`scripts/mkaxe.sh`) llevaron el kernel a 495 KB con sólo dos programas
   de 2,5 KB. Se resolvió en el script escribiendo de a 4 bytes. Un
   inicializador de arreglo constante (o un bloque `data` con bytes que se
   pueda copiar con `rep movsb`) evitaría ese código: hoy `data` sólo se usa
   para alinear.

No es de Copihue pero conviene dejarlo escrito: un `let` global en un programa
de anillo 3 cae en la página de código (solo lectura) y mata al proceso con
`#PF`; los programas de usuario guardan estado en la página de la pila.

## Pedidos de RD-03 (TCP endurecido), con Copihue v0.34.1

Sin `asm()` nuevo; todo compiló con v0.34.1. Una sola cosa para anotar:

1. **El número de TCB (8) es un literal repetido.** Aparece en los tamaños de
   40 arreglos `tc_*` (`[i64; 8]`, y `[i64; 32]` para las tablas de bloques
   fuera de orden), en 11 bucles `while (i < 8)` y en los índices de los
   buffers (`t * 4096`). Pasar de 6 a 8 se hizo con un `sed` por número de
   línea. Habría que poder escribir el tamaño una vez (`const N = 8;` y
   `[i64; N]`). **No probé** si v0.34.1 ya lo acepta; no lo usé, así que no es
   un fallo comprobado, es una duda anotada.

Los campos por conexión siguen siendo arreglos paralelos indexados a mano
(`tc_una[t]`, `tc_ool[t * 4 + k]`). Funciona, pero un error de índice no lo
detecta nadie; tampoco comprobé si Copihue permite un arreglo de `struct`
global con acceso `tc[t].una`.

## Cerrado en v0.27.0 y v0.27.1

Un arreglo adentro de `packed struct` ahora mide `N * sizeof(T)`.
`FsEnt` (nombre `[u8; 16]`, tamaño, cantidad, `[u32; 8]`) sale en 56
bytes, no en 13. `sizeof` y `offsetof` lo comprueban en `fs_layout`,
`blk_layout` y `axe_layout`. El sector en disco sigue siendo el de
`docs/fs.md`.

`save_context(&ctx)` / `restore_context(&ctx)` y `label` /
`label_addr` reemplazan el marco de `sched_go` y de `enter_user`.
`interrupt fn` con `*InterruptFrame` o `*PfFrame` (primer campo
`error_code`) reemplaza el `rbp` del PIT y del `#PF`. El kernel no
tiene `asm()`.

En v0.26.1 esta sonda de Ethernet salía en 0 sin mensaje. `EthHdr`
medía 4 bytes, `etype` quedaba en el offset 2 y `e.dst[0] = 255` no
almacenaba. v0.27.0 lo cierra. En v0.27.3, `copihue --flat 0x10000 -S`
mide `EthHdr` 14, `ArpPkt` 42, `IpPkt` 34, `IcmpEcho` 12, `ZoneStr`
16, `TrEv` 40 y `RxD` 16, con los `offsetof` del fuente. El store
`e.dst[0] = 255` escribe el byte. La red, las trazas y las zonas
leen esos structs. La trama y el disco no cambian: los campos de más
de un byte de la trama van en dos `u8`, en orden de red.

## Cerrado en v0.27.3

`cld()` y `std()` ensamblan, también en `bits 16`. `clear_df` es
`cld()` antes de `lodsb` y de `rep_stosd`. `pushfd` / `popfd` queda
en `check_long_mode`, porque ahí se prueba el bit ID, y en
`trace_save_if`, porque ahí se guardan los flags (en 64 bits
`pushfd()` emite `pushfq`).

`jmp rax` y `jmp [resume_rip]` existen dentro de `naked`. El
planificador no los usa: `restore_context` salta solo y el PIT
cambia de proceso con `frame = (saved_ksp + 120) as *InterruptFrame`.

`ebx` se puede asignar en `bits 16`. El token de INT 15h vive ahí.
Un `if (ebx == 0)` igual lo pisa (`mov ebx, eax` con el cero del
comparando), así que `get_e820` copia el token a memoria antes de
mirarlo y lo restaura al volver al lazo.

`syscall(n, a, ...)` existe en `--flat`. En v0.27.3 el programa de la
zona seguía con `syscall()` sin argumentos: el resultado quedaba en
`rax` y el caso de abajo lo pisaba igual.

## Cerrado en v0.28.1: `rax` sobrevive al `if` y al `while`

Un `if` o un `while` cuya condición es una comparación salta por los
flags. No deja 0 o 1 en `rax`. Un store de una constante que cabe en
el apuntado es `mov tamaño [addr], imm` y no pasa por `rax`.

La cuota de `src/user/zona.lap` quedó así. `r` es un local de
`zone_pages` (pila de `0x402000`). Un `let` dentro del `_start` naked
caería en la página de código, y el kernel la mapea solo lectura:

```copihue
let r: i64 = 0;
let n: i64 = 0;
while (r == 0 && n <= 8) {
    r = syscall(8);
    if (r == 0) { n = n + 1; }
}
if (r == 0 - 1) { say_quota(); }
```

`copihue --flat 0x400000 -S` con este pin escribe la syscall y guarda
`r` antes de comparar. Al salir del `while` recarga ese slot, resta 1
y salta con `jne`. No hay `sete`:

```
mov rax, 8
syscall
mov [rbp-8], rax
```

```
mov rax, [rbp-8]
push rax
mov rax, 0
push rax
mov rax, 1
mov rbx, rax
pop rax
sub rax, rbx
mov rbx, rax
pop rax
cmp rax, rbx
jne .L23
call say_quota
```

En QEMU 8.2.2, `make qemu-test` de la imagen con el pin v0.28.1
terminó en 0. La línea de la zona fue `zone fs, denied, syscall,
quota mem 32473, escape`: la syscall 2 denegada devolvió -1 (`zone
syscall denied`) y la cuota también (`zone quota ok`). El resultado
no se perdió. El `make qemu-test` de v0.29.2 también imprimió esa
línea de resumen y terminó en 0. El de v0.29.4 también: `zone fs,
denied, syscall, quota mem 32473, escape`, código 0.

## Cerrado en v0.29.2: el `while` y el `if` restauran `ebx`

En `bits 16` la comparación sigue siendo `cmp eax, ebx`. Alrededor
hay `push ebx` y `pop ebx`. `pop` no toca los flags, así que un
`while (c != 0)` ya no deja el cero del comparando en `ebx`.

Esta función se compiló con `copihue --freestanding` de este pin. No
se ensambló y no se arrancó:

```copihue
bits 16 naked fn while_keeps() {
    ebx = 7;
    let c: u16 = 1;
    while (c != 0) { c = 0; }
}
```

```
mov ebx, 7
mov eax, 1
mov [__loc_while_keeps_0], eax
.L0:
mov eax, [__loc_while_keeps_0]
push ebx
push eax
push edx
mov eax, 0
mov ebx, eax
pop edx
pop eax
cmp eax, ebx
pop ebx
je .L1
mov eax, 0
mov [__loc_while_keeps_0], eax
```

El cuerpo escribe el cero en memoria y no en `ebx`. El `pop ebx`
devuelve el 7. El fallo de v0.28.1 (el `while` dejaba `ebx` en 0, el
siguiente `int 0x15` reiniciaba el mapa y QEMU imprimía `e820 n=16`)
queda cerrado por ese `push` / `pop`.

## Cerrado en v0.29.4: un `+` fuera de la condición restaura `ebx`

En v0.29.2, `di = di + 24` fuera de un `if` o un `while` dejaba 24 en
`ebx`. Este pin hace `push ebx` antes del sumando y `pop ebx` después
del `add`. Esta función se compiló con `copihue --freestanding` de este
pin. No se arrancó:

```copihue
bits 16 naked fn add_clobber() {
    ebx = 7;
    di = di + 24;
}
```

```
add_clobber:
mov ebx, 7
movzx eax, di
push ebx
push eax
push edx
mov eax, 24
mov ebx, eax
pop edx
pop eax
add eax, ebx
pop ebx
mov di, ax
```

El `pop ebx` devuelve el 7. El changelog de v0.29.4 dice que `-`, `&`,
`|`, `^`, `*`, `/`, `%` y un desplazamiento hacen el mismo par (el
desplazamiento también guarda `ecx`), y que una comparación usada como
valor hace el `pop` después del `cmp` y antes del `sete`. Esas otras
formas no se compilaron en este árbol.

`get_e820` ya no copia el token. `ebx = 0` abre el mapa. Después de
`int 0x15` el conteo y `di = di + 24` restauran `ebx`, y `if (ebx == 0)`
mira el token. `copihue --flat 0x8200 -S` de este pin, sobre
`build/stage2.lap`, escribe esto entre el `int` y ese uso:

```
mov dword [di+20], 1
mov eax, 59424
int 21
```

```
movzx eax, word [32768]
push ebx
push eax
push edx
mov eax, 1
mov ebx, eax
pop edx
pop eax
add eax, ebx
pop ebx
movzx eax, ax
mov word [32768], ax
movzx eax, di
push ebx
push eax
push edx
mov eax, 24
mov ebx, eax
pop edx
pop eax
add eax, ebx
pop ebx
mov di, ax
```

```
mov eax, ebx
push ebx
```

`[di+20]` y `[32768]` son un operando de memoria. El `pop ebx` del `+`
ocurre antes del store. v0.30.0 mete `movzx eax, ax` entre ese `pop` y
el `mov word`: el destino es un `u16` y el `+` recorta. El store sigue
escribiendo `ax`. El mapa para antes de `di >= 0x8184`, así que el
conteo no pasa de 16 bits. `lgdt` de esta etapa es `lgdt [gdtr]`,
después de que `get_e820` vuelve.

En QEMU 8.2.2, `make qemu-test` de esta imagen terminó en 0 e imprimió
`e820 n=7` y `pmm free=32480 base=0x0000000000100000
end=0x0000000007fe0000`. El humo de 10 s
(`timeout 10 qemu-system-x86_64 -drive format=raw,file=build/lapageriaos.img
-display none -no-reboot -serial file:…`, sin disco de datos) salió
124 y la serie mostró `e820 n=7`, las siete entradas (la usable de
1 MB termina en `0x7fe0000`) y el mismo `pmm free=32480`. No fue 1 ni
16.

## Sigue abierto: un store de dirección no simple, y `lgdt` / `lidt` / `invlpg` sin etiqueta

Un store cuya dirección no es un número, un registro desnudo o
`reg±disp` sigue dejando esa dirección en `ebx`. `lgdt`, `lidt` e
`invlpg` de un puntero que no es una etiqueta de `data` mueven la
dirección a `bx` o a `ebx`. Una etiqueta (`lgdt(&gdtr)`) sigue siendo
`lgdt [gdtr]` y no toca `ebx`.

Estas funciones se compilaron con `copihue --freestanding` de este pin
y se ensamblaron con nasm. No se arrancaron:

```copihue
data gdtr {
    dw 39;
    dd 0;
}

bits 16 naked fn store_clobber() {
    ebx = 7;
    *((di + si) as *u16) = 1;
}

bits 16 naked fn lgdt_label() {
    ebx = 7;
    lgdt(&gdtr);
}

bits 16 naked fn lgdt_reg() {
    ebx = 7;
    lgdt(di);
}
```

```
store_clobber:
mov ebx, 7
movzx eax, di
push ebx
push eax
push edx
movzx eax, si
mov ebx, eax
pop edx
pop eax
add eax, ebx
pop ebx
push eax
mov eax, 1
pop ebx
mov word [ebx], ax
```

```
lgdt_label:
mov ebx, 7
lgdt [gdtr]
```

```
lgdt_reg:
mov ebx, 7
movzx eax, di
mov bx, ax
lgdt [bx]
```

El `+` de `di + si` restaura el 7. El store de después hace `pop ebx`
con la dirección y `mov word [ebx], ax`. `ebx` sale con esa dirección,
no con 7. `mov bx, ax` pisa la mitad baja del token. `lidt(di)` e
`invlpg(di)` salen igual (`lidt [bx]`, `invlpg [bx]`). En `bits 32`,
`*((edi + esi) as *u32) = 1` termina en `pop ebx` / `mov dword [ebx], eax`.

`get_e820` no usa esos casos entre el `int 0x15` y el `if (ebx == 0)`.
`*((di + 20) as *u32) = 1` es `[di+20]` y va antes del `int`. El conteo
escribe en `[32768]`. Los stores `kern_packet+N` sí pasan por `ebx`, y
están en `load_kernel`, antes de `get_e820`. `lgdt(&gdtr)` es la
etiqueta y va después. En `protected_mode` (`bits 32`) no hay
`int 0x15` ni un uso del token.

## v0.30.0: el `<<` de un `u8` recorta

Un `u8` (un byte de un arreglo o de un campo) operado con un literal
que cabe en 8 bits sigue siendo `u8`. El desplazamiento usa el
operando izquierdo, así que `(b[0] & 255) << 8` recorta después del
`shl` y el byte alto queda en 0. El `or` de dos `u8` también recorta.
Esta función se compiló con `copihue --freestanding` de este pin. No
se ejecutó:

```copihue
fn pack(b: *u8) -> i64 {
    return ((b[0] & 255) << 8) | (b[1] & 255);
}
```

```
shl rax, cl
movzx rax, al
```

```
or rax, rbx
movzx rax, al
```

El mismo `<<` con el byte ensanchado a `i64` no recorta el
desplazamiento ni el `or`:

```copihue
fn pack_wide(b: *u8) -> i64 {
    return (((b[0] & 255) as i64) << 8) | (b[1] & 255);
}
```

```
shl rax, cl
```

```
or rax, rbx
```

No pedimos que un `<<` de `u8` deje de recortar. El kernel ensancha
con `as i64` donde el byte es la parte alta de un entero de más de 8
bits: la palabra IDENTIFY (`ata_id_word`), la MAC que se reescribe en
el e1000, el ethertype, el largo IP, el fragmento, el id y la
secuencia ICMP, el opcode ARP y el byte impar del checksum. `hi` y
`lo` de `net_csum` siguen sin tipo: el acumulador es `i64` y `(hi <<
8) | lo` no recorta. `ata_pio_out` hace lo mismo con `let lo` y `let
hi`.

El CRC-32 no cambió de forma. `crc` no tiene tipo, así que sigue en
`i64`. `p[i] & 255` recorta a `u8` (`movzx rax, al`) y el valor ya
estaba en 0..255. El `>> 1` es del acumulador, y `& 0x7FFFFFFF`
después. `parse_int` resta `'0'` solo dentro de `line[i]` entre `'0'`
y `'9'`; el `movzx rax, al` deja 0..9. `fs_commit` hace `s.gen + 1`
con `gen` en `u32` (`mov eax, eax`). Es un solo `add`: el `u32` que
vuelve a `s.gen` es el mismo que el store recortaba antes, también si
`gen` era `0xFFFFFFFF` (el local `i64` sí difiere en ese borde; no se
ejecutó). `e_rd` hace `p[0] & 0xFFFFFFFF` (`mov eax, eax`); el MMIO es
de 32 bits y el `i64` devuelto es ese valor con ceros arriba. Las
páginas y las PTE se mueven en `i64` / `u64`. No hay un `<<` de un
`u32` en esta imagen. Los contadores (`ticks`, IRQ, trazas) son
`i64`.

## Para v0.31.0: conversiones implícitas puntero/entero

El chequeo de v0.30.0 (`899dc7de`) ya separa puntero de entero. Lo que sigue
acepta sin `as` es lo que este árbol usa. Se listó compilando boot,
stage2, kernel y los dos programas de usuario con el fuente de
`899dc7de`, anotando cada permiso de `check_types` y cada `+`/`-`
entre puntero e entero. El compilador del repositorio no se tocó.
Cero errores. No apareció `ptr+int`, ni un puntero pasado a un
`i64`, ni `*volatile T` asignado a `*T`, ni `*i8` contra `*u8`.

Un literal entero no negativo puede inicializar cualquier puntero.
Son direcciones físicas:

- `console.lap` 36, 49 y 72: `*u16 = 0xB8000`
- `pmm.lap` 104: `*u16 = 0x8000`
- `pmm.lap` 193: `*u8 = 0x300000`
- `sched.lap` 307: `*u8 = 0x10000`
- `sched.lap` 334: `*u8 = 0x300000`
- `sched.lap` 356: `*u8 = 0x400000`
- `shell.lap` 276: `*u8 = 0x200000`
- `usermode.lap` 116: `*u8 = 0x400000`
- `usermode.lap` 150: `*u64 = 0x1000`
- `usermode.lap` 152: `*u64 = 0x2000`
- `zone.lap` 355 y 365: `*u8 = 0x401C00`

Tiene que seguir permitido. Un entero que no es literal no se asigna
a un puntero sin `as` (ya es error en 0.30.0) y este árbol no lo hace.

`kernel.lap` 31: `bss_end() - bss_start()` es `*u8 - *u8` y el
resultado es `i64`. Es el largo de la `.bss`. Tiene que seguir
siendo un entero.

Estos builtins reciben la dirección en un hueco sin tipo. El
argumento es `&` de un struct, o sea un puntero:

- `stage2.lap` 120: `lgdt(&gdtr)` (en `bits 16` el tipo es dirección)
- `gdt.lap` 111: `lgdt(&gdtr)` (`*DescPtr`)
- `idt.lap` 262: `lidt(&idtr)` (`*DescPtr`)
- `gdt.lap` 121: `restore_context(&shell_ctx)` (`*Ctx`)
- `sched.lap` 479 y `usermode.lap` 158: `save_context(&shell_ctx)` (`*Ctx`)

`lgdt`, `lidt`, `save_context` y `restore_context` tienen que seguir
aceptando ese puntero. `invlpg` en este árbol recibe un `i64` (`va` o
el literal `0x300000`), no un puntero.

El resto ya es `as` y tiene que seguir compilando, no volverse
implícito: `i64` a `*T` y a `*volatile u32`, puntero a `i64`/`u64`
antes de sumar (`p as i64 + n`, `gdt as u64`, `idt as u64`), `*u8` a
un puntero de struct, y `(byte & 255) as i64` antes de un `<<`. Una
cadena literal ya es `*u8`; no es un entero.

## Cerrado en v0.31.0: el estrechamiento y `&struct` en QEMU

v0.31.0 pide `as` para meter un entero más ancho en un campo, un
elemento, un store, un argumento o un `return`. Este árbol agrega los
75 que lista el CHANGELOG de Copihue. Después de eso, `boot.lap`,
`stage2.lap`, `kernel.lap` y los dos programas de usuario compilan
sin otro error. Las conversiones de la sección anterior siguen
implícitas: no salió un diagnóstico nuevo en un literal a puntero, en
`bss_end() - bss_start()`, ni en `lgdt` / `lidt` / `save_context` /
`restore_context`.

El ensamblado `-S` del kernel coincide con v0.30.0 salvo el dígito
del banner. `boot.bin` y `stage2.bin` (con el marcador de sectores en
0) coinciden byte a byte. Un `as` de esos 75 no agrega una máscara
que el store de v0.30.0 no tuviera. El límite de la IDT es 767 y cabe
en el `u16`. El largo del descriptor de envío queda entre 60 y 2048
antes del `as u16`. El CRC-32 ya vuelve enmascarado a 32 bits.

En QEMU 8.2.2 el humo de 10 s mostró `gdt load` y después `gdt ok`,
y llegó a `lapageria>`. Ese prompt sale después del `lgdt` de la
etapa 2 y del `lgdt(&gdtr)` del kernel. `make qemu-test` terminó en
0: el PIT avanzó (ticks 100 → 200 en 935 ms), la IRQ1 contó 151
teclas, el `#PF` y el `#UD` imprimieron su línea, el round-robin
devolvió `timer=29 yield=4` y la zona imprimió `zone fs, denied,
syscall, quota mem 32473, escape`. Esos caminos pasan por
`lidt(&idtr)`, `save_context(&shell_ctx)` y
`restore_context(&shell_ctx)`. No queda un pedido nuevo.

## Mitad alta, sin pedido nuevo

`copihue --flat 0xFFFFFFFF80010000` en v0.31.0 emite `org` de esa
dirección. NASM 2.16.01 `-f bin` no rellena el hueco: `kernel.bin`
de esta imagen mide 157775 bytes y el primer byte es `_start`.
`mov rax, símbolo` sale `mov rax, imm64` con la dirección canónica
(`__bss_end` es `0xFFFFFFFF8003BEFC`). `section_start` / `section_end`
devuelven esa misma dirección y `nx_ranges` las usa. Un `jmp`
relativo desde la etapa 2 hasta ahí no cabe en rel32; el salto es
`jmp rax`, que el lenguaje ya tenía. No hace falta `section @ addr`
ni un caso mínimo nuevo.

## Operando absoluto de 64 bits (SG-01 parte 2)

`*(0xFFFF800000001000 as *u8)` (carga o store con dirección constante que
no cabe en disp32 con signo) sale `[abs 0x1000]`: nasm avisa `dword
displacement exceeds bounds` y trunca en silencio. `0xFFFFFFFF80010000`
sí funciona porque es disp32 con signo. Pedido: error de compilación, o
`mov r64, imm64` y acceso por registro. Contorno en `src/user/ataque.lap`:
la dirección va en un `*u8` local. Lo detectó la prueba: el ataque 3 leyó
`0x1000` en vez de la mitad alta.

**Resuelto en v0.42.4.** El contorno se quitó: los ataques 3 y 4 vuelven a
usar `*(0xFFFF800000001000 as *u8)` y `make qemu-test` pasa (los 14
ataques mueren solo al proceso). Al subir de v0.34.1 a v0.42.4 no salió
ninguno de los errores nuevos (dirección constante fuera de rango en bits
16/32, reg+disp fuera de 32 bits con signo, constantes de más de 32 bits
en bits 16/32, constante que no cabe en un registro nombrado) en el
kernel, la etapa 1, la etapa 2 ni los programas de usuario: no hubo nada
que corregir.

## División por cero y registros de 16 bits (SG-02)

1. `x / 0` y `x % 0` compilan a `test rbx, rbx` / `xor rax, rax`
   (salida 0) antes del `idiv` (y `push edx` / `test ebx, ebx` en 16 y
   32 bits). El lenguaje no puede provocar un `#DE` por divisor cero, y
   sin `asm()` no hay otra forma de probar el `#DE` de anillo 3. La
   prueba usa `INT64_MIN / -1`, que sí desborda el cociente en el
   `idiv` (el divisor `-1` no es 0). Pedido: un intrínseco de división
   sin guarda (`div_raw(a, b)`), o una opción de compilación que quite la
   guarda, para poder probar el camino del divisor cero.
2. `cx = n * 256;` en `bits 16` da `assignment to undeclared variable
   'cx'`; `ecx = ...` sí compila (así lo hace `get_e820` con `ecx = 24`).
   Contorno en `stage2.lap`: `ecx` (CX es lo que lee INT 15h AH=87h).
   Pedido: aceptar `cx` como destino en `bits 16`.
3. `let d: i64 = 0 - *(p as *u8);` recorta el resultado a 8 bits
   (`movzx rax, al` después del `sub`): el tipo de la expresión es el
   del `*u8`. `let one: i64 = *(p as *u8); let d: i64 = 0 - one;` sí
   da -1. Contorno en `src/user/ataque.lap`. Pedido: promover a `i64`
   el resultado de una resta cuyo destino es `i64`, o avisar del recorte.

**Resuelto en v0.42.5** (los tres):

1. `div_raw(a, b)` y `rem_raw(a, b)`. `/` y `%` siguen con guarda. El
   ataque `r` (`div_raw(1, z)`) y el `m` (`rem_raw(1, z)`) de
   `src/user/ataque.lap` dan #DE por divisor cero, con `z` leído de
   memoria; `tests/qemu_shell_test.sh` exige vec 0, sin código de error
   y el `idiv` en el RIP, igual que `z`.
2. `cx = n * 256;` compila en `bits 16`. `stage2.lap` ya no usa `ecx`
   en la copia con INT 15h AH=87h (sí en `get_e820` y en los bucles,
   donde nunca fue contorno).
3. `let d: i64 = 0 - *(0x401C20 as *u8);` da -1. El `ataque` `z` lo usa
   directo y se quitó el local intermedio. El changelog de v0.42.5 dice
   que en campos y arreglos el recorte sigue; en este árbol no hay
   ningún `0 - *u8` ni `0 - p[i]` en esas posiciones.

## Leer RFLAGS.IF (RD-01)

Código que corre tanto en el hilo del shell (IF en 1) como dentro de una
interrupción o una syscall (IF en 0) no puede hacer `cli(); ...; sti();`
sin saber en cuál está: el `sti()` encendería interrupciones donde no
debe. No encontré un intrínseco para leer RFLAGS en 64 bits (el README
de Copihue lista `pushfd`/`popfd`; no los probé en este kernel). En `net.lap` se contorneó con funciones aparte
(`net_*_locked` para el hilo; las otras sin cli/sti) y con que `net_tx`
no duerma nunca. Pedido: `read_rflags()` o un par `irq_save()` /
`irq_restore(flags)` en `--flat` de 64 bits.

**Resuelto en v0.42.5.** `irq_save()` devuelve RFLAGS (`u64`) y hace `cli`;
`irq_restore(f)` es `popfq`. Se usan en las secciones críticas con `cli()`
/ `sti()` de `ata`, `net`, `tcp` (`tcp test`), `nx`, `hh`, `usermode`,
`sched`, `exec` y `zone`, y en `trace_save_if` / `trace_restore_if`, que
dejan de ser `naked` con `pushfd` / `popfd`. Dos cosas que ahí cambian
por el anidamiento: `sched_go` restaura los flags que encontró, así que
`exec`, `exec2`, `zone exec` y `sched` (que ya hacen `irq_save` antes de
llamarlo) restauran después de `sched_go()`. Quedan con `sti()` /
`cli()` a mano, porque no son una sección crítica sino una espera con
`hlt`: `udp_recv` (`udp.lap`) y `tcp_sleep` (`tcp.lap`); y los de
arranque o de excepción (`idt_init`, `cpu_fault`, `kmain`, `boot.lap`,
`stage2.lap`), donde IF ya se sabe.

## OB-01 (trazas), con Copihue v0.42.4

Sin `asm()` nuevo y sin contornos nuevos: nada del lenguaje bloqueó el
trabajo. Dos notas, ninguna con contorno:

1. `tr_req[1] = id;` con `tr_req: [u8; 8]` e `id: i64` da `expected u8,
   found i64`; hay que escribir `id as u8`. Es coherente con el resto del
   lenguaje; se anota porque el mensaje no sugiere el cast. Mínimo:

       let b: [u8; 4];
       fn f(x: i64) { b[0] = x; }

2. Los programas de anillo 3 de este repositorio (`src/user/*.lap`) siguen
   sin cadenas: cada palabra va como constante de 8 bytes (`say8`), por
   convención del repositorio. **No probé** si v0.42.4 con `--flat 0x400000`
   acepta literales de cadena en esos programas (el kernel sí las usa).
   `traza.lap` sigue la convención y ocupa 3981 de 4080 bytes. Mínimo para
   probar:

       fn emit(c: i64) { syscall(1, c); }
       fn _start() { let s: *u8 = "ok\n"; emit(s[0]); syscall(5); }

## OB-02 (marcas rdtsc, cambio de zona, aislamiento), con Copihue v0.42.5

Sin `asm()` nuevo y sin contornos nuevos. Lo de v0.42.5 que el kernel usa y
que **corrió en QEMU 8.2.2** (`make qemu-test`): `irq_save()` /
`irq_restore(f)` (en las secciones críticas y en las trazas), `div_raw` y
`rem_raw` (los ataques `r` y `m` dan #DE por divisor cero, con el `idiv`
en el RIP), `cx = n * 256` en `bits 16` (la etapa 2 carga el kernel de
1 MiB de la prueba grande), `0 - *(… as *u8)` en un `let` de `i64` (el
ataque `z` sigue dando #DE, o sea el divisor es -1 y no 255) y `rdtsc()`
(las marcas crecen en los 32 `pit` seguidos). No se probó `read_rflags()`
ni `rdrand` / `rdseed`: `qemu64` no tiene `rdrand`. El ISN de TCP (RD-02,
pedido 1) ya usa `rdtsc()` en lugar del PIT y el CMOS (OB-02b); sigue
sin `rdrand`.

Dos notas, ninguna con contorno:

1. `tr_ring[slot].tsc = rdtsc() as i64;` y `irq_restore(tr_fl_tmp as u64)`
   piden el `as`: `rdtsc()` e `irq_save()` devuelven `u64` y el campo y la
   variable de las trazas son `i64`. Es coherente con el resto; se anota
   porque el mensaje no sugiere el cast.
2. Un programa de anillo 3 de unos 3 KB (`par.lap`, 3265 bytes) hace crecer
   el kernel unos 24 KB al embeberse (`par_img.lap`, 4 bytes por asignación;
   ver RD-02, pedido 2). No bloquea nada, pero el kernel pasó de 714 a 770
   sectores en este cambio entre el pin nuevo, `par` y las rutas nuevas.

## FS-02 (directorios, indirectos, scrub, raíz por zona), con Copihue v0.42.5

Compiló sin cambios en el compilador y sin `asm()` nuevo. Lo que usa el
kernel nuevo y **corrió en QEMU** (`make qemu-fs2-test`): `packed struct`
con `[u32; 16]` adentro (`FsIno`, 84 bytes, `fs_layout` lo mide con
`sizeof` / `offsetof`), un `*u32` sobre `blk_data` para el bloque
indirecto, `*FsDe` sobre un offset calculado con `as i64`, arreglos
globales `[i64; N]` como pila y como tabla, y `put_hex` de un CRC de 32 bits.

Lo que **se evitó, sin haberlo probado**, por prudencia (no es un fallo
comprobado):

1. **Recursión.** El barrido de alcanzabilidad (`fs_visit`, `fs_reach_run`)
   usa una pila explícita en un arreglo global (`fs_stk`, 1100 entradas)
   en lugar de llamarse a sí mismo. No se probó si la recursión de
   `fn` compila ni cuánta pila tiene la syscall (`0x70000`/`0x78000`).
2. **Arreglos locales.** `console.lap` anota que un índice sobre un arreglo
   local emite una syscall de host. Todos los buffers del fs son globales
   (`fs_ib`, `fs_dt`, `fs_bl`, …); ninguno es un `let x: [T; N]` de función.

Dos incomodidades, ninguna con contorno raro:

3. **Los tamaños son literales repetidos.** 73728 (72 KiB), 144 (bloques
   por archivo), 64 (entradas por directorio), 1100 (pila del barrido) y 1024
   (bloques del disco) aparecen en el fuente varias veces, a mano. Un
   `const` global usable en `[T; N]` evitaría desajustes. No se probó si
   v0.42.5 ya lo acepta (pedido de RD-03, igual de abierto).
4. **El cast al guardar en un campo `u32` es obligatorio.** `e.ino = x;` con
   `x: i64` no se probó sin `as u32`; el código lo escribe siempre, como
   el fs viejo.

Tamaño: el kernel pasó de 394009 a 406754 bytes (770 a 795 sectores, de
2048 posibles) y la `.bss` de 145 KB a 246 KB (`fs_big` de 72 KiB, `fs_dt`
de 2 KiB y la pila del barrido).

## FS-05

Nada del lenguaje bloqueó FS-05 (tarea ociosa, guardia de `fs rm`, espera
del ATA por el contador del PIT). `&idle_loop` como dirección de una `fn`,
`idle_stack as i64` sobre un arreglo global y `outb`/`inb` compilaron como
estaba previsto. Dos incomodidades:

1. **Programas de anillo 3 de una sola página.** `src/user/par.lap` está a
   pocos bytes del tope de `mkaxe` (4080). Un segundo bucle de gasto de CPU
   (`hog_short`) no cabía y se resolvió con un solo `hog(n)` y el dígito del
   modo como exponente (`1 << (m - 29)`). Un programa de usuario de más de
   una página aliviaría esto. Además, `hog` ya no acumula `s = s + i` (para
   ahorrar bytes); no se investigó cuánto cambia el costo por vuelta entre
   las dos versiones, por eso la prueba mide ticks cobrados y no vueltas.
   FS-05b: el modo `k<d>` (gasta CPU hasta `10*d` ticks cobrados, syscall 28)
   reemplazó al dígito de vueltas, que dependía de la velocidad del anfitrión.
   Para que cupiera hubo que quitar el modo viejo, juntar `m = ... & 255` en
   una línea y escribir `ck` sin variable; `par.bin` queda en 4078 bytes de
   4080. Una variante con un solo bucle y `&&` en el `if` salió unos 40
   bytes más grande que el bucle doble.
2. **Sin `const` global** (igual que arriba): `ATA_PIT_PERIOD` y
   `ATA_PIT_TIMEOUT` son `let` globales normales.

## OB-03 (par y parcpu, `zone ls`), con Copihue v0.42.5

Nada bloqueó la tarea; compiló sin `asm()` nuevo. Dos notas:

1. **Programas de anillo 3 de una sola página (el cargador lo resolvió en
   EX-01; ver la sección de abajo).** `par.bin`
   estaba en 4078 de 4080 bytes. Se eligió dividir el programa (`par` y
   `parcpu`) y no subir el tope: el límite no es solo de `mkaxe.sh`. El
   código del proceso es una página de 4 KiB en `0x400000`, y `0x401000`
   (búfer de traza), `0x401800` y `0x401C00` (nombre y datos) son
   direcciones fijas que los programas ya usan; `zone_plant_*` rechaza
   `n > 4096`. Un ejecutable de varias páginas obligaría a mover esos
   búferes y a cambiar `exec_prepare`, la carga y todos los programas de
   usuario. No se probó. Pedido al lenguaje (sigue valiendo): un modo de
   salida que no pague 4 bytes por asignación al embeber (`mkaxe.sh`) y un
   optimizador de bucles/locales; `par` bajó a 3919 bytes solo con sacar
   el modo `k`.
2. **Sin `const`.** `parcpu` repite los topes de lectura (2000000 y 1000) como
   literales. Mismo pedido de RD-03.

## EX-01 (AXE2, programas de varias páginas), con Copihue v0.42.5

Nada del lenguaje bloqueó la tarea: el cargador, el layout y la prueba se
escribieron con lo que ya había (`packed struct` de 32 bytes con `sizeof` y
`offsetof`, `else if`, `as u32`/`as u8`, arreglos globales de 64 KiB).
Pedidos que sí salieron, cada uno con su contorno:

1. **Un programa `--flat` no puede declarar datos ni bss.** *CERRADO en v0.44.1 (`--axe2`, EX-05; ver arriba).* No hay forma de que
   `copihue --flat 0x400000` entregue un binario con una sección de datos
   inicializados, ni de decir cuánta bss necesita (el kernel sí la cuenta:
   `__bss_start` / `__bss_end` en `kernel.asm`, que el `Makefile` lee con
   `awk`). Contorno: `grande.lap` direcciona sus páginas de datos con
   constantes (`0x400000 + k`), el patrón de las páginas 2 y 3 lo escribe el
   kernel al armar el archivo (`big_make`, `exec.lap`) y el tamaño en memoria
   lo fija la cabecera AXE2 (`mem`). No se probó si un `let` global en un
   programa de usuario cae después del código en `--flat`. Pedido: una opción
   que escriba un AXE2 completo (texto, datos y tamaño de bss) o que al menos
   imprima el tamaño de bss, y una forma de dejar un arreglo global
   inicializado.
2. **Sin alineación de una función a una página.** *CERRADO en v0.44.1 (`align(N)`, EX-05).* No se puede forzar que una
   función empiece en `0x401000` para tener código real en una segunda página
   de texto; por eso el texto de `grande` es una sola página y `grandew`
   (texto de 2 páginas) solo prueba que la segunda página queda de solo
   lectura. Pedido: `align(4096)` o un `org` dentro de un archivo.
3. **El tope de 4080 bytes sigue en `mkaxe.sh`** (cerrado en EX-02: ver abajo). El cargador acepta hasta 64
   KiB, pero el único camino de un programa compilado al disco es
   `mkaxe.sh`, que embebe el AXE1 en el kernel con una asignación de 4 bytes
   (unos 20 bytes de código cada una), y solo empaca AXE1. Un programa
   compilado de más de una página de código necesita un modo `--axe2` de
   `mkaxe.sh` (no se hizo: el kernel pagaría ~5 bytes por byte de programa) o
   un cargador desde el anfitrión. Es el mismo pedido de OB-03: una salida que
   no pague 4 bytes por asignación al embeber. `par` y `parcpu` no se
   reunieron.
4. **Sin `const`** (igual que arriba): `0x410000`, `0x411000` y `0x412000`
   son literales repetidos en `sched.lap`, `exec.lap` y `udp.lap`.

## EX-02 (mkaxe.sh empaca AXE2), con Copihue v0.42.5

Cerrado en el repositorio, sin el compilador: `scripts/mkaxe.sh` empaca AXE2
(`-d` datos, `-b` bss; docs/exec.md). Eso no cambia el pedido 1 de EX-01, que
sigue abierto y es lo que falta para que un programa use datos de verdad:

1. **`--flat` sigue sin datos ni bss** *(CERRADO en v0.44.1, EX-05)* (pedido 1 de EX-01, sin cambios en
   v0.42.5; no se volvió a probar con una versión más nueva). `pag2.lap` y
   `atk2.lap` son solo texto; sus páginas de datos las arma el Makefile con
   `printf` y `dd`, y los programas las direccionan con constantes
   (`0x401000`, `0x402000`). Lo que pide el empaquetador, y que el compilador
   podría darle: (a) el tamaño de la bss en alguna forma legible (hoy `-b` lo
   escribe a mano quien arma el Makefile), (b) un arreglo global inicializado
   que quede en el binario después del texto, alineado a página. No se probó
   si un `let` global en un programa de usuario cae después del código en
   `--flat`.
2. **Alinear una función a una página** *(CERRADO en v0.44.1, `align(N)`, EX-05)* (pedido 2 de EX-01). `mkaxe.sh` rellena
   el texto con ceros hasta la página, pero un texto de dos páginas con código
   real en la segunda solo sale de un binario más largo de 4096 bytes.
   `atk2w` (texto de 2 páginas) es `atk2` con el campo `text` cambiado en el
   kernel: prueba la protección de la segunda página, no código ahí.
3. **Costo de embeber.** `mkaxe.sh` ya salta las palabras en cero, pero el texto
   sigue costando unos 6 bytes de kernel por byte de texto (`pag2`: 12323
   bytes de kernel para 2106 de texto y 4096 de datos casi vacíos, medido
   como diferencia de `kernel.bin`). Extrapolado, un programa denso de 64 KiB
   de texto pagaría unos 380 KiB (estimación, no se midió). Sigue siendo el pedido de OB-03: una salida que
   no pague una asignación por palabra al embeber, o un cargador desde el
   anfitrión.
