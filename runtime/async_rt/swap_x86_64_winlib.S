/* UR-017 (NoxPy, v2.2.116): Windows `noxrt.lib` arşivinin fiber bağlam üyesi. `swap_x86_64.S` ile aynı kod + çalışma zamanının `kernel32`/CRT dışındaki
 * sistem kütüphaneleri için `.drectve` bağlayıcı yönergesi (`#pragma comment(lib, ...)` karşılığı): Zig std'nin Windows yolu `ntdll`
 * (`LdrRegisterDllNotification`, `NtCreateFile`, `RtlQueryPerformanceCounter` ...), soketler `ws2_32`, TLS sertifika deposu `crypt32`, `advapi32`.
 * Bu üye her bağlamada çekilir (çalışma zamanı `nox_swap_context`e başvurur); MSVC `link` / `lld-link` kütüphaneleri Windows SDK'den kendiliğinden bağlar.
 * Yönerge YALNIZCA arşivdedir: `noxrt.o` + `swap_asm.o` ile `zig cc` üzerinden bağlanan `noxc` programları etkilenmez. */
#include "swap_x86_64.S"

	.section .drectve,"yn"
	.ascii " -defaultlib:ntdll -defaultlib:ws2_32 -defaultlib:crypt32 -defaultlib:advapi32"
