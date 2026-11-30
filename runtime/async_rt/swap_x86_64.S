/*
 * Nox async runtime — x86-64 (SysV ABI) bağlam değişimi (bkz.
 * nox-teknik-spesifikasyon.md §3.21/Faz R.2). aarch64 sürümünün
 * (`swap_aarch64.S`) AKSİNE, SysV ABI'de callee-saved (çağrı-korumalı)
 * yazmaçlar (rbx, rbp, r12-r15) HER ZAMAN yığın üzerinden `push`/`pop`
 * edilir — bu yüzden `Context` (bkz. fiber.zig) yalnızca TEK bir alan
 * (`sp`) taşır; kaydedilen yazmaçların KENDİSİ fiber'ın KENDİ yığınının
 * İÇİNDE yaşar (aarch64'ün ayrı, düz alanlı `Context`inin AKSİNE).
 *
 * **XMM/YMM yazmaçları KAYDEDİLMEZ:** SysV ABI'de XMM0-15'in TÜMÜ
 * caller-saved'dir (aarch64'ün d8-d15'inin AKSİNE, ki onlar callee-saved'dir
 * ve BU YÜZDEN aarch64 sürümünde AÇIKÇA kaydedilir) — x86-64'te bağlam
 * değişimi İÇİN hiçbir SIMD/float durumu SAKLANMASI GEREKMEZ.
 *
 * `nox_swap_context(old: *Context [rdi], new: *Context [rsi])`:
 *   - Çağrı-korumalı 6 yazmacı (rbp, rbx, r12, r13, r14, r15 — BU SIRAYLA)
 *     KENDİ yığınına `push`lar, SONUÇ `rsp`i `old->sp`e (offset 0) yazar.
 *   - `new->sp`i `rsp`e YÜKLER, AYNI 6 yazmacı TERS sırayla `pop`lar,
 *     `ret` (yığındaki bir SONRAKİ değere atlar — bu, `new`in EN SON
 *     kaydedildiği NOKTAYA ya da fiber.zig'in `Fiber.createWithStack`ının
 *     EL İLE inşa ettiği SAHTE ilk çerçeveye "atlar").
 *
 * **Sahte ilk çerçeve hizalaması (KRİTİK, bkz. fiber.zig'in belge notu):**
 * `Fiber.createWithStack`, İLK KEZ resume edilecek bir fiber İÇİN bu
 * fonksiyonun ÇAĞIRACAĞI `pop` dizisinin BEKLEDİĞİ AYNI 7 sözcüklük
 * (6 yazmaç + dönüş adresi) düzeni YIĞINA elle YAZAR — `ctx.sp`in KENDİSİ
 * bu sahte çerçevenin BAŞLANGICINI (16 bayt hizalı) gösterir.
 */
#if defined(__APPLE__)
#define SYM(name) _##name
#else
#define SYM(name) name
#endif

#if defined(_WIN32)
/*
 * Faz LL.3 (bkz. nox-teknik-spesifikasyon.md §3.71): Windows x64 çağrı
 * kuralı SysV'den İKİ yönden FARKLIDIR — (1) callee-saved (çağrı-korumalı)
 * GENEL AMAÇLI yazmaç kümesi FARKLIDIR: SysV'nin rbp/rbx/r12-r15'ine EK
 * olarak Win64'te rdi/rsi de ÇAĞRI-KORUMALIDIR (SysV'de İKİSİ de çağıran-
 * korumalıdır); (2) Win64'te XMM6-XMM15 ÇAĞRI-KORUMALIDIR (SysV'nin AKSİNE,
 * ki ORADA TÜM XMM0-15 çağıran-korumalıdır — bkz. bu dosyanın SysV
 * gövdesinin belge notu, "XMM/YMM yazmaçları KAYDEDİLMEZ") — bu YÜZDEN
 * Windows dalı AYRICA XMM6-15'i (10 × 16 bayt = 160 bayt) KAYDETMEK
 * ZORUNDADIR, aksi halde bir fiber-değişimi SIRASINDA CANLI bir kayan-
 * noktalı değer SESSİZCE bozulabilir. `movdqu` (hizasız) KULLANILIR —
 * hizalama GARANTİSİ gerekmez, yalnızca DOĞRU bayt-ofsetleri gerekir.
 * İlk argüman (`old`) rcx'te, ikinci (`new`) rdx'tedir (SysV'nin rdi/rsi'sinin
 * AKSİNE).
 *
 * **Sahte ilk çerçeve** (bkz. `fiber.zig`nin `createWithStack`ının Windows
 * dalı) AYNI 232 baytlık düzeni (160 xmm + 8×8 gpr + 8 dönüş adresi) ELLE
 * yazar — `rbx`, SysV dalıyla AYNI "kaçak self işaretçisi" hilesini taşır
 * (`trampoline`in KENDİSİ zaten platform-bağımsız, yalnızca rbx okur).
 */
.text
.balign 16
.globl SYM(nox_swap_context)
SYM(nox_swap_context):
    push %rbp
    push %rbx
    push %rdi
    push %rsi
    push %r12
    push %r13
    push %r14
    push %r15
    sub $160, %rsp
    movdqu %xmm6, 0(%rsp)
    movdqu %xmm7, 16(%rsp)
    movdqu %xmm8, 32(%rsp)
    movdqu %xmm9, 48(%rsp)
    movdqu %xmm10, 64(%rsp)
    movdqu %xmm11, 80(%rsp)
    movdqu %xmm12, 96(%rsp)
    movdqu %xmm13, 112(%rsp)
    movdqu %xmm14, 128(%rsp)
    movdqu %xmm15, 144(%rsp)
    mov %rsp, (%rcx)
    mov (%rdx), %rsp
    movdqu 0(%rsp), %xmm6
    movdqu 16(%rsp), %xmm7
    movdqu 32(%rsp), %xmm8
    movdqu 48(%rsp), %xmm9
    movdqu 64(%rsp), %xmm10
    movdqu 80(%rsp), %xmm11
    movdqu 96(%rsp), %xmm12
    movdqu 112(%rsp), %xmm13
    movdqu 128(%rsp), %xmm14
    movdqu 144(%rsp), %xmm15
    add $160, %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rsi
    pop %rdi
    pop %rbx
    pop %rbp
    ret

/* UR-015 (v2.2.117): `--host-abi` bellek yetersizliği bariyeri — Windows x64. COFF `build-obj`, Zig modülüne C kaynağı eklendiğinde Zig kodunu atar
 * (Faz LL.6), bu yüzden `runtime/c_glue/host_guard.c` Windows'ta bu ayrı fiber nesnesinde taşınır. Aşağıdaki kod o C dosyasının
 * `zig cc -S -O2 -g0 -target x86_64-windows-gnu -fno-asynchronous-unwind-tables -fno-stack-protector` çıktısıdır (`__builtin_setjmp`: tüm callee-saved
 * yazmaçlar ve xmm6-15 trampoline'da saklanır; `__builtin_longjmp` yalnızca rbp/rsp/devam adresini geri yükler — `RtlUnwindEx` YOK). host_guard.c
 * değişirse yeniden üretin.
 * v2.2.120: `NOX_NO_HOST_GUARD` tanımlıyken bu bölüm atlanır — çalışma zamanını (`runtime/host.zig`: `nox_host_guard_push/pop`, `nox_host_after_oom`) İÇERMEYEN
 * yalıtılmış async_rt testleri (`async-rt-test`: fiber/scheduler/channel/io/worker_pool) bu nesneyi bağlar; COFF bağlayıcısı nesneyi bütünüyle aldığından
 * bariyerin dış başvuruları orada çözümsüz kalıyordu (v2.2.117–119 Windows CI kırmızı). */
#if !defined(NOX_NO_HOST_GUARD)
	.def	nox_host_guarded;
	.scl	2;
	.type	32;
	.endef
	.text
	.globl	nox_host_guarded
	.p2align	4
nox_host_guarded:
.seh_proc nox_host_guarded
	pushq	%rbp
	.seh_pushreg %rbp
	pushq	%r15
	.seh_pushreg %r15
	pushq	%r14
	.seh_pushreg %r14
	pushq	%r13
	.seh_pushreg %r13
	pushq	%r12
	.seh_pushreg %r12
	pushq	%rsi
	.seh_pushreg %rsi
	pushq	%rdi
	.seh_pushreg %rdi
	pushq	%rbx
	.seh_pushreg %rbx
	subq	$280, %rsp
	.seh_stackalloc 280
	leaq	128(%rsp), %rbp
	.seh_setframe %rbp, 128
	movaps	%xmm15, 128(%rbp)
	.seh_savexmm %xmm15, 256
	movaps	%xmm14, 112(%rbp)
	.seh_savexmm %xmm14, 240
	movaps	%xmm13, 96(%rbp)
	.seh_savexmm %xmm13, 224
	movaps	%xmm12, 80(%rbp)
	.seh_savexmm %xmm12, 208
	movaps	%xmm11, 64(%rbp)
	.seh_savexmm %xmm11, 192
	movaps	%xmm10, 48(%rbp)
	.seh_savexmm %xmm10, 176
	movaps	%xmm9, 32(%rbp)
	.seh_savexmm %xmm9, 160
	movaps	%xmm8, 16(%rbp)
	.seh_savexmm %xmm8, 144
	movaps	%xmm7, (%rbp)
	.seh_savexmm %xmm7, 128
	movaps	%xmm6, -16(%rbp)
	.seh_savexmm %xmm6, 112
	.seh_endprologue
	movq	%r8, -32(%rbp)
	movq	%rdx, -40(%rbp)
	movq	%rcx, -56(%rbp)
	leaq	-96(%rbp), %rdx
	movq	%rcx, -48(%rbp)
	callq	nox_host_guard_push
	movl	%eax, -20(%rbp)
	leaq	-128(%rbp), %rax
	movq	%rax, -96(%rbp)
	movq	%rsp, -80(%rbp)
	leaq	.LBB0_7(%rip), %rax
	movq	%rax, -88(%rbp)
	xorl	%eax, %eax
	jmp	.LBB0_2
.LBB0_7:
	movl	$1, %eax
.LBB0_2:
	testl	%eax, %eax
	movq	-48(%rbp), %rdi
	je	.LBB0_4
	movq	-56(%rbp), %rdi
	leaq	-96(%rbp), %rdx
	movq	%rdi, %rcx
	callq	nox_host_after_oom
	movl	%eax, %esi
	jmp	.LBB0_5
.LBB0_4:
	movq	-32(%rbp), %rcx
	callq	*-40(%rbp)
	movl	%eax, %esi
	cmpl	$0, -20(%rbp)
	je	.LBB0_6
.LBB0_5:
	leaq	-96(%rbp), %rdx
	movq	%rdi, %rcx
	callq	nox_host_guard_pop
.LBB0_6:
	movl	%esi, %eax
	movaps	-16(%rbp), %xmm6
	movaps	(%rbp), %xmm7
	movaps	16(%rbp), %xmm8
	movaps	32(%rbp), %xmm9
	movaps	48(%rbp), %xmm10
	movaps	64(%rbp), %xmm11
	movaps	80(%rbp), %xmm12
	movaps	96(%rbp), %xmm13
	movaps	112(%rbp), %xmm14
	movaps	128(%rbp), %xmm15
	addq	$280, %rsp
	popq	%rbx
	popq	%rdi
	popq	%rsi
	popq	%r12
	popq	%r13
	popq	%r14
	popq	%r15
	popq	%rbp
	retq
	.seh_endproc
	.def	nox_host_oom_longjmp;
	.scl	2;
	.type	32;
	.endef
	.globl	nox_host_oom_longjmp
	.p2align	4
nox_host_oom_longjmp:
.seh_proc nox_host_oom_longjmp
	pushq	%rbp
	.seh_pushreg %rbp
	movq	%rsp, %rbp
	.seh_setframe %rbp, 0
	.seh_endprologue
	movq	(%rcx), %rbp
	movq	8(%rcx), %rax
	movq	16(%rcx), %rsp
	jmpq	*%rax
	.seh_endproc
#endif /* !NOX_NO_HOST_GUARD */

#else
.text
.balign 16
.globl SYM(nox_swap_context)
SYM(nox_swap_context):
    push %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rsp, (%rdi)
    mov (%rsi), %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
#endif
