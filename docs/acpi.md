# ACPI: RSDP, RSDT/XSDT y MADT (ACPI-01)

`src/kernel/copihue/acpi.lap`. El kernel encuentra el RSDP por BIOS y por
UEFI, valida la RSDT o la XSDT y la MADT (`'APIC'`) y guarda lo que la MADT
dice del sistema: la dirección del Local APIC, `PCAT_COMPAT`, las CPUs, los
I/O APIC y los Interrupt Source Override. **Solo lee**: nada cambia el
enrutamiento de interrupciones (el 8259 y el PIT siguen igual, ver
[apic.md](apic.md)), ni se arrancan los otros procesadores.

## Bootinfo (BIOS y UEFI)

El kernel es el mismo binario plano en los dos caminos. Lo que el cargador le
pasa va en un bloque de 32 bytes en el físico `0x81C0`, entre el mapa E820
(`0x8000`, termina en `0x8184`) y la etapa 2 (`0x8200`):

| Desplazamiento | Campo | BIOS (`stage2.lap`) | UEFI (`loader.lap`) |
|---|---|---|---|
| +0 u32 | magic `0x4942504C` (`"LPBI"`) | sí | sí |
| +4 u32 | versión | 1 | 1 |
| +8 u64 | dirección física del RSDP | 0 | la de la ConfigurationTable, o 0 |
| +16 u32 | GUID con que se encontró | 0 | 20 (ACPI 2.0), 10 (ACPI 1.0), 0 |
| +20 u32 | firmware | 1 | 2 |
| +24 u64 | reservado | 0 | 0 |

`acpi_bootinfo()` lo copia a globales al entrar a `kmain`, antes de
`pmm_init`. Sin el magic o con otra versión, o con un firmware que no es 1 ni
2, el estado es `bootinfo` y no se lee nada de ACPI.

## Dónde está el RSDP

- **BIOS** (`acpi_find_bios`): el u16 del físico `0x40E` es el segmento de
  la EBDA; si no es 0 y `seg << 4` cae en `0x500..0x9FC00`, se barre su primer
  KiB, y después `0x000E0000..0x000FFFFF`, en pasos de 16 bytes buscando
  `"RSD PTR "`. Un candidato con la firma que no valida no corta el barrido:
  si después aparece uno válido se usa ese; si no aparece ninguno, el estado es
  el del primer candidato malo (por ejemplo `checksum where=rsdp`) y no
  `notfound`. En QEMU (SeaBIOS) el RSDP está en la ROM (`0x000f52e0`,
  `rsdp_from=rom`), revisión 0, OEM `BOCHS`.
- **UEFI** (`efi_cfg_find` en `src/uefi/loader.lap`): antes de
  `ExitBootServices` el cargador recorre las `NumberOfTableEntries` (+0x68) de
  `EFI_SYSTEM_TABLE.ConfigurationTable` (+0x70; entradas de 24 bytes: GUID y
  `VendorTable`) buscando el GUID de ACPI 2.0
  `8868e871-e4f1-11d3-bc22-0080c73c8881` y, si no está, el de ACPI 1.0
  `eb9d2d30-2d88-11d3-9a16-0090273fc14d`. Imprime
  `uefi: acpi rsdp=0x... guid=acpi20` (o `acpi10`, o
  `uefi: acpi rsdp none (no ACPI GUID in ConfigurationTable)`) y, ya fuera de
  los servicios de arranque, escribe el bootinfo (`uefi: bootinfo at 0x81c0`).
  El kernel valida ese RSDP y **no** barre la ROM: con RSDP 0 el estado es
  `notfound where=uefi`. En QEMU con OVMF el RSDP está en RAM alta
  (`0x0f77e014` con `-m 256`), revisión 2, con XSDT.

## Mapeo

Nada se lee por la identidad baja: la página 0, donde está `0x40E`, no está
mapeada (leer NULL en anillo 0 es un #PF), y las tablas pueden estar sobre
los 2 MiB (OVMF las deja en RAM alta).
`acpi_map(pa, len)` pone las páginas físicas de `[pa, pa + len)` en
`ACPI_VA = 0x3FFC0000`, hasta `ACPI_WIN_PAGES = 32` (128 KiB, justo
`0xE0000..0xFFFFF`), en las tablas base (CR3 `0x1000`, con `lapic_cr3_in`),
con flags `0x1 | NX`: presente, **solo lectura**, sin bit de usuario y sin
ejecución. Cada `acpi_map` desmapea la anterior, y `acpi_init` deja la
ventana vacía al terminar: después del arranque no queda nada de ACPI
mapeado. Comparte el PT de `LAPIC_VA` (`0x3FFFF000`).

`acpi_map` falla (estado `map`, `acpi map=<causa>`) con `range` (pa negativa,
bits sobre el 52 o `pa + len` da la vuelta), `window` (más de 32 páginas) o el
`MAP_E_*` de `map_in`.

## Validación

Regla `sshhole`: un estado por causa, y nunca se guardan datos de una tabla
que no pasó todas las comprobaciones.

- **RSDP** (`acpi_rsdp_check`): firma `"RSD PTR "`; suma de los 20 bytes de
  ACPI 1.0 = 0 mod 256; con `revision >= 2`, `length >= 36` (y `<= 4096`, y
  dentro de lo mapeado) y suma de `length` bytes = 0 (el checksum extendido;
  `length` es 36 en todo firmware conocido). La XSDT solo se lee con
  `revision >= 2`.
- **Raíz**: XSDT si `revision >= 2` y la dirección no es 0; si no, RSDT. Las
  dos en 0: `noroot`.
- **Toda tabla con cabecera** (`acpi_table`): se mapean los 36 bytes de la
  cabecera, la firma tiene que ser la esperada (`RSDT`, `XSDT`, `APIC`),
  `36 <= length <= 65536`, se mapea la tabla entera y la suma de **todos** sus
  bytes tiene que dar 0 mod 256.
- **RSDT/XSDT**: `length - 36` múltiplo de 4 (RSDT) u 8 (XSDT); ninguna
  entrada puede ser 0 (`nullptr`). De cada entrada se mapean 4 bytes para ver
  la firma; la primera `APIC` es la MADT. Sin ninguna: `nomadt`. Las demás
  tablas no se validan porque no se leen.
- **MADT**: `length >= 44` (cabecera, `lapic_addr` y `flags`). Cada
  subentrada: quedan al menos 2 bytes, su `length >= 2` (si no, un `length` 0
  sería un bucle infinito), `off + length <= length de la tabla` y, por tipo,
  al menos 8 bytes (tipo 0), 12 (tipo 1) o 10 (tipo 2). Una que no cumple da
  `entry where=madt_entry` con `off`, `type` y `len` (`type=-1` si sobraba un
  solo byte al final).

### Lo que se guarda de la MADT

| Tipo | Campos | Tope |
|---|---|---|
| 0 Processor Local APIC | `acpi_id`, `apic_id`, `flags` (bit 0 enabled, bit 1 online-capable) | 16 |
| 1 I/O APIC | `ioapic_id`, `addr`, `gsi_base` | 4 |
| 2 Interrupt Source Override | `bus`, `irq` (origen), `gsi`, `flags` (polaridad y disparo) | 16 |

Lo que pasa del tope se cuenta pero no se guarda: `acpi` imprime el total y
`stored=` por separado, así nunca parece que hay menos de las que hay. Las
otras subentradas (NMI, LAPIC NMI, override de dirección, x2APIC...) se
cuentan en `other=`.

### Estados

| `acpi_state` | Causa |
|---|---|
| 0 `unprobed` | todavía no se probó |
| 1 `ok` | RSDP, raíz y MADT válidos |
| 2 `notfound` | ningún RSDP en EBDA/ROM (BIOS) o el cargador no lo dio (UEFI) |
| 3 `checksum` | suma distinta de 0 (`where`: `rsdp`, `rsdp_ext`, `rsdt`, `xsdt`, `madt`) |
| 4 `length` | `length` fuera de rango, tabla truncada o raíz sin entradas enteras |
| 5 `map` | `acpi_map` falló (`map=range`, `window` o un `MAP_E_*`) |
| 6 `nomadt` | la raíz no tiene tabla `APIC` |
| 7 `signature` | la tabla apuntada no tiene la firma esperada |
| 8 `entry` | subentrada de la MADT mal formada (`off`, `type`, `len`) |
| 9 `noroot` | RSDT 0 y (con revisión >= 2) XSDT 0 |
| 10 `nullptr` | una entrada de la RSDT/XSDT es 0 |
| 11 `bootinfo` | sin bootinfo (magic, versión o firmware desconocido) |

Al arrancar sale una línea: `acpi: ok src=bios rev=0 cpus=2 ioapics=1 isos=5`
o `acpi: fail <estado> where=<estructura> src=<bios|uefi|none>`. Ningún error
de ACPI detiene el arranque.

## Comandos

`acpi` imprime lo que se parseó al arrancar (no vuelve a leer las tablas, y
está permitido con zonas en segundo plano). Por UEFI con `-smp 2`:

```
acpi state=ok src=uefi rsdp_from=bootinfo
acpi rsdp=0x0f77e014 rev=2 oem=BOCHS guid=acpi20
acpi root=xsdt rsdt=0x0f77d074 xsdt=0x0f77d0e8 entries=6
acpi madt=0x0f778000 len=128 lapic=0xfee00000 flags=0x00000001 pcat_compat=1 other=1
acpi cpus=2 enabled=2 stored=2
acpi cpu acpi_id=0 apic_id=0 flags=0x00000001 enabled=1 online_capable=0
acpi cpu acpi_id=1 apic_id=1 flags=0x00000001 enabled=1 online_capable=0
acpi ioapics=1 stored=1
acpi ioapic id=0 addr=0xfec00000 gsi_base=0
acpi isos=5 stored=5
acpi iso bus=0 irq=0 -> gsi=2 flags=0x00000000
acpi iso bus=0 irq=5 -> gsi=5 flags=0x0000000d
acpi iso bus=0 irq=9 -> gsi=9 flags=0x0000000d
acpi iso bus=0 irq=10 -> gsi=10 flags=0x0000000d
acpi iso bus=0 irq=11 -> gsi=11 flags=0x0000000d
```

Por BIOS la primera línea es `acpi state=ok src=bios rsdp_from=rom`, el RSDP
`0x000f52e0 rev=0 oem=BOCHS` (sin `guid=`) y la raíz `root=rsdt` con
`xsdt=0x00000000` y 4 entradas. Con un estado que no es `ok` sale
`acpi where=<estructura>` y, según el caso, `map=`, `off= type= len=` o
`magic= fw=`. Con palabras de más (`acpi foo`): `acpi fail 1 args` y nada
del estado; espacios al final no son un argumento.

`acpitest` pasa por las mismas funciones (`acpi_map`, `acpi_rsdp_check`,
`acpi_find_madt`, `acpi_parse_madt`) 27 casos armados en un búfer de la
`.bss` (`acpi_tbuf`, físico contiguo): una MADT válida (2 CPUs, un I/O APIC,
un ISO), y la misma con un bit cambiado (`checksum`), firma `APIX`
(`signature`), `length` 30, 40 y 128 KiB (`length`), subentradas de `length`
0 y 1, más allá del fin, bajo el mínimo de los tipos 0, 1 y 2 y un byte suelto
(`entry`); RSDP 1.0 y 2.0 válidos, firma, checksum de 20 bytes, `length` 20 y
checksum extendido malos; RSDT válida, sin MADT, con una entrada nula, con
`length` que no es `36 + 4n` y con checksum malo, sin raíz, y `acpi_map` con
una dirección negativa y con un tramo de 33 páginas. Imprime
`acpitest ok <caso> state=<estado> where=<estructura>` por caso y
`acpitest pass=27 fail=0 reparse=ok`: al final borra lo parseado y vuelve a
parsear las tablas reales, con el mismo resultado que al arrancar. Corre con
IF = 0 y CR3 `0x1000`.

## Prueba

`tests/qemu_acpi01_test.sh` (`make qemu-acpi01-test`, también en
`make qemu-test`). Tres arranques: BIOS `-smp 1`, BIOS `-smp 2` y UEFI (OVMF,
q35, `-m 256`) `-smp 2`; sin firmware UEFI falla, salvo `ACPI01_NO_UEFI=1`,
que lo dice con una línea `SKIP`. En cada uno, 10 `ok`:

1. La línea de arranque `acpi: ok src=<bios|uefi> rev=N cpus=<1|2> ioapics=1 isos=N`.
2. RSDP: por BIOS alineado a 16 y dentro de la EBDA o de `0xE0000..0xFFFFF`;
   por UEFI `rsdp_from=bootinfo`, `guid=acpi20` y la misma dirección que
   imprimió el cargador (`uefi: acpi rsdp=`).
3. Raíz: XSDT si `rev >= 2` y hay XSDT, si no RSDT distinta de 0.
4. MADT: `lapic=0xfee00000`, igual a la base de `apic`; `PCAT_COMPAT`;
   `len >= 44`.
5. `acpi cpus=N enabled=N stored=N` y una línea por CPU con `apic_id` 0 (y 1
   con `-smp 2`), `enabled=1`.
6. `acpi ioapics=1` con `addr=0xfec00000 gsi_base=0`.
7. ISO: entre ellos `irq=0 -> gsi=2`, y tantas líneas como dice `isos=`.
8. `acpi foo` y `acpi 1 2` dan `acpi fail 1 args` sin estado; `acpi   ` no.
9. `acpitest`: los 27 casos, cada uno con su estado y su estructura.
10. Después de `acpitest`, `acpi` da exactamente lo mismo que antes.

Contra la base `25745ba` falla (salida 1) en el primer paso: no hay línea
`acpi:` al arrancar. Logs: `docs/acpi01-vs-base-25745ba.log` y
`docs/acpi01-vs-acpi-01.log`.

## Lo que falta (hitos siguientes)

- ~~Programar el I/O APIC con lo de la MADT (ISO incluidos) y apagar el 8259.~~
  Hecho en IOAPIC-01 ([ioapic.md](ioapic.md)).
- Arrancar los AP de la lista de CPUs (INIT-SIPI-SIPI) y el planificador SMP.
- x2APIC (subentradas tipo 9) y el override de dirección del LAPIC (tipo 5).
- FADT, DSDT y AML (apagado, botón de encendido, PCIe por MCFG).
