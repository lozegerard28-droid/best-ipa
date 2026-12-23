/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * SelfJITMemory.c — Note's (StikKit)
 * Substrat self-JIT pour les appareils TXM (iOS 26+, iOS 27) : M2.
 *
 * Sur TXM, une page anonyme rendue exécutable n'est pas exécutable
 * (SIGKILL, CODESIGNING « Invalid Page »). Seule une région allouée et
 * préparée par le débogueur attaché (StikKit / script universal.js) peut
 * exécuter du code. Protocole (brk #0xf00d, voir SelfJITBrk.S) :
 *   1. brk #0x69            → sonde : répond si le script sert les brk.
 *   2. brk #0xf00d, x16=1   → x0=0, x1=taille : le script exécute
 *      `_M<taille>,rx` (allocation RX dans notre processus) puis écrit 0x69
 *      via le débogueur au début de chaque page de 16 Kio
 *      (prepare_memory_region) ; il renvoie l'adresse dans x0.
 *   3. Alias RW des mêmes pages physiques par vm_remap (pas de débogueur).
 *   4. Auto-test : écriture de code via l'alias RW, sys_icache_invalidate,
 *      relecture via RX, appel via RX → doit retourner 42.
 *   5. brk #0xf00d, x16=0   → D : détache le débogueur. La région RX reste
 *      exécutable après le détachement ; il n'y a pas de seconde allocation.
 *
 * Dérivé de Husk src/ios-jit/husk-ios-jit.c, husk-brk.S (Leviidev/Husk,
 * GPL-2.0-or-later), eux-mêmes dérivés de AetherPS4-iOS
 * src/core/ios/ios_jit_allocator.cpp (shadPS4, GPL-2.0-or-later).
 */

#include <stdarg.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <setjmp.h>
#include <signal.h>
#include <unistd.h>
#include <pthread.h>
#include <sys/time.h>
#include <sys/ucontext.h>
#include <mach/mach.h>
#include <mach/vm_map.h>
#include <libkern/OSCacheControl.h>
#include <os/log.h>

#if defined(__arm64__) || defined(__aarch64__)
#define STIK_HAVE_BRK 1
extern void    *stik_brk_get_jit_mapping(void *addr, size_t len);
extern void     stik_brk_jit_detach(void);
extern uint64_t stik_brk_probe(void);
extern uint64_t stik_brk_legacy_probe(void);
#else
#define STIK_HAVE_BRK 0
#endif

#define STIK_LOG(fmt, ...)                                                     \
    do {                                                                       \
        os_log(OS_LOG_DEFAULT, "[notes-jit] " fmt, ##__VA_ARGS__);             \
        fprintf(stderr, "[notes-jit] " fmt "\n", ##__VA_ARGS__);               \
    } while (0)

/* ------------------------------------------------------------ état partagé */

static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static uint8_t *g_rx;
static uint8_t *g_rw;
static size_t g_size;
static atomic_bool g_ready;
static char g_status[512] = "inconnu";

static void set_status(const char *fmt, ...)
{
    char buf[512];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    pthread_mutex_lock(&g_lock);
    strlcpy(g_status, buf, sizeof(g_status));
    pthread_mutex_unlock(&g_lock);
    STIK_LOG("%s", buf);
}

const char *stik_jit_last_status(void)
{
    return g_status;
}

/* ------------------------------------------------- garde des brk non servis */
/*
 * Un brk non servi par le débogueur est un vrai SIGTRAP (mort du processus).
 * Le drapeau thread-local n'est posé que pendant un brk d'un de nos appels :
 * le gestionnaire avance pc de 4 et met x0 à 0 (échec propre), exactement
 * comme le ferait le script. Tout autre SIGTRAP/SIGBUS est réémis.
 */

static _Thread_local bool g_expecting_jit_trap;
static struct sigaction g_prev_sigtrap;
static struct sigaction g_prev_sigbus;

static void stik_jit_trap_handler(int sig, siginfo_t *info, void *ctx)
{
    (void)info;
    if (g_expecting_jit_trap && ctx != NULL) {
        ucontext_t *uc = (ucontext_t *)ctx;
#if defined(__arm64__) || defined(__aarch64__)
        uc->uc_mcontext->__ss.__pc += 4;
        uc->uc_mcontext->__ss.__x[0] = 0;
#endif
        return;
    }
    struct sigaction *prev = (sig == SIGTRAP) ? &g_prev_sigtrap : &g_prev_sigbus;
    sigaction(sig, prev, NULL);
    raise(sig);
}

int stik_jit_install_trap_guard(void)
{
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_flags = SA_SIGINFO;
    sa.sa_sigaction = stik_jit_trap_handler;
    sigemptyset(&sa.sa_mask);
    int r1 = sigaction(SIGTRAP, &sa, &g_prev_sigtrap);
    int r2 = sigaction(SIGBUS, &sa, &g_prev_sigbus);
    return (r1 == 0 && r2 == 0) ? 0 : -1;
}

/* Installé dès le chargement du framework (début de vie de l'app). */
__attribute__((constructor)) static void stik_jit_constructor(void)
{
    stik_jit_install_trap_guard();
}

/* ------------------------------------------------------------ accesseurs */

int stik_jit_is_ready(void)
{
    return atomic_load(&g_ready) ? 1 : 0;
}

uint64_t stik_jit_rx(void)
{
    return (uint64_t)(uintptr_t)g_rx;
}

uint64_t stik_jit_rw(void)
{
    return (uint64_t)(uintptr_t)g_rw;
}

uint64_t stik_jit_size(void)
{
    return (uint64_t)g_size;
}

static void stik_detach_locked(void)
{
#if STIK_HAVE_BRK
    g_expecting_jit_trap = true;
    stik_brk_jit_detach();
    g_expecting_jit_trap = false;
#endif
}

void stik_jit_detach_now(void)
{
    stik_detach_locked();
}

/* ------------------------------------------------------------- auto-test */
/*
 * Preuve fonctionnelle : le code écrit via l'alias RW doit être visible et
 * exécutable via l'alias RX (mêmes pages physiques, préparées par le
 * débogueur). Retourne 42.
 */
static bool stik_jit_selftest_region(uint8_t *rx, uint8_t *rw)
{
    /* movz w0, #42 ; ret */
    static const uint32_t kCode[2] = { 0x52800540u, 0xD65F03C0u };
    if (rx == NULL || rw == NULL) {
        return false;
    }
    memcpy(rw, kCode, sizeof(kCode));
    sys_icache_invalidate(rx, sizeof(kCode));

    uint32_t readback[2];
    memcpy(readback, rx, sizeof(readback));
    if (readback[0] != kCode[0] || readback[1] != kCode[1]) {
        STIK_LOG("auto-test : l'alias RX ne reflète pas les écritures RW (0x%08x 0x%08x)",
                 readback[0], readback[1]);
        return false;
    }
    STIK_LOG("auto-test : alias RX = alias RW (0x%08x 0x%08x) — appel du code généré à %p",
             readback[0], readback[1], (void *)rx);
    int (*fn)(void) = (int (*)(void))(void *)rx;
    int result = fn();
    if (result != 42) {
        STIK_LOG("auto-test : code généré exécuté mais retour %d (attendu 42)", result);
        return false;
    }
    STIK_LOG("auto-test : PASS — code généré exécuté via l'alias RX, retour 42");
    return true;
}

int stik_jit_run_selftest(void)
{
    if (!atomic_load(&g_ready) || g_rx == NULL || g_rw == NULL) {
        return -1;
    }
    return stik_jit_selftest_region(g_rx, g_rw) ? 1 : 0;
}

/* ------------------------------------------------------------- allocation */
/*
 * Retour : 0 = région prête et prouvée ; 1 = sonde brk #0x69 non servie
 * (débogueur absent) ; 2 = allocation RX refusée ; 3 = alias RW impossible ;
 * 4 = auto-test en échec ; 5 = déjà prête.
 * La session debugger est refermée (brk #0xf00d x16=0 → D) dès que la sonde
 * a répondu, sauf en cas de sonde non servie.
 */
int stik_jit_claim_and_detach(size_t bytes, uint64_t *out_rx, uint64_t *out_rw, double *out_ms)
{
    if (out_ms != NULL) *out_ms = 0;
    if (out_rx != NULL) *out_rx = 0;
    if (out_rw != NULL) *out_rw = 0;
#if !STIK_HAVE_BRK
    set_status("brk #0xf00d indisponible sur cette architecture");
    return 1;
#else
    if (bytes == 0) {
        set_status("taille demandée nulle");
        return 2;
    }
    bytes = (bytes + 0x3FFFull) & ~(size_t)0x3FFF; /* multiple de 16 Kio */
    if (atomic_load(&g_ready)) {
        set_status("région self-JIT déjà prête (%zu Mio)", g_size >> 20);
        return 5;
    }
    struct timeval tv0, tv1;
    gettimeofday(&tv0, NULL);

    /* 1. Sonde brk #0x69 : répond si universal.js est en place. 50 essais ×
     *    100 ms : le débogueur est dans l'aide JIT (autre processus) et peut
     *    attacher quelques secondes après le démarrage de l'aide. */
    uint64_t probe = 0;
    for (int i = 0; i < 50 && probe == 0; i++) {
        g_expecting_jit_trap = true;
        probe = stik_brk_probe();
        g_expecting_jit_trap = false;
        if (probe == 0) {
            usleep(100 * 1000);
        }
    }
    if (probe == 0) {
        set_status("sonde brk #0x69 non servie (débogueur absent ou script arrêté)");
        return 1;
    }
    STIK_LOG("sonde brk #0x69 servie (0x%llx) — demande d'une région RX de %zu Mio",
             (unsigned long long)probe, bytes >> 20);

    /* 2. Région RX via brk #0xf00d (x16=1, x0=0, x1=taille). */
    void *rx = NULL;
    for (int attempt = 1; attempt <= 3 && rx == NULL; attempt++) {
        g_expecting_jit_trap = true;
        rx = stik_brk_get_jit_mapping(NULL, bytes);
        g_expecting_jit_trap = false;
        if (rx == NULL && attempt < 3) {
            usleep(50 * 1000);
        }
    }
    if (rx == NULL) {
        set_status("brk #0xf00d : région RX refusée par le débogueur");
        stik_detach_locked();
        return 2;
    }
    STIK_LOG("région RX accordée : %p (%zu Mio)", rx, bytes >> 20);

    /* 3. Alias RW des mêmes pages physiques (vm_remap), près de rx (±2 Gio)
     *    pour que QEMU TCG (tcg_splitwx_diff) puisse l'utiliser plus tard. */
    vm_address_t rw = 0;
    vm_prot_t cur_prot = VM_PROT_NONE, max_prot = VM_PROT_NONE;
    kern_return_t kr = KERN_NO_SPACE;
    const uintptr_t step = 16u << 20, reach = (uintptr_t)2 << 30;
    for (uintptr_t off = 0; off <= reach && kr != KERN_SUCCESS; off += step) {
        for (int side = 0; side < 2 && kr != KERN_SUCCESS; side++) {
            uintptr_t want = side == 0 ? (uintptr_t)rx + bytes + off
                                       : (uintptr_t)rx - bytes - off;
            if (side == 1 && (uintptr_t)rx < bytes + off + step) {
                continue;
            }
            rw = (vm_address_t)want;
            kr = vm_remap(mach_task_self(), &rw, (vm_size_t)bytes, 0, VM_FLAGS_FIXED,
                          mach_task_self(), (vm_address_t)rx, FALSE,
                          &cur_prot, &max_prot, VM_INHERIT_NONE);
        }
    }
    if (kr != KERN_SUCCESS) {
        rw = 0;
        kr = vm_remap(mach_task_self(), &rw, (vm_size_t)bytes, 0, VM_FLAGS_ANYWHERE,
                      mach_task_self(), (vm_address_t)rx, FALSE,
                      &cur_prot, &max_prot, VM_INHERIT_NONE);
    }
    if (kr != KERN_SUCCESS) {
        set_status("alias RW refusé (vm_remap : %d)", (int)kr);
        vm_deallocate(mach_task_self(), (vm_address_t)rx, (vm_size_t)bytes);
        stik_detach_locked();
        return 3;
    }
    kr = vm_protect(mach_task_self(), rw, (vm_size_t)bytes, FALSE,
                    VM_PROT_READ | VM_PROT_WRITE);
    if (kr != KERN_SUCCESS) {
        set_status("alias RW refusé (vm_protect : %d)", (int)kr);
        vm_deallocate(mach_task_self(), rw, (vm_size_t)bytes);
        vm_deallocate(mach_task_self(), (vm_address_t)rx, (vm_size_t)bytes);
        stik_detach_locked();
        return 3;
    }
    STIK_LOG("alias RW établi : rw=%p rx=%p (%+lld octets)", (void *)rw, rx,
             (long long)((uintptr_t)rw - (uintptr_t)rx));

    /* 4. Auto-test d'exécution. */
    if (!stik_jit_selftest_region((uint8_t *)rx, (uint8_t *)rw)) {
        set_status("auto-test d'exécution en échec (page préparée non exécutable)");
        vm_deallocate(mach_task_self(), rw, (vm_size_t)bytes);
        vm_deallocate(mach_task_self(), (vm_address_t)rx, (vm_size_t)bytes);
        stik_detach_locked();
        return 4;
    }

    gettimeofday(&tv1, NULL);
    double ms = (tv1.tv_sec - tv0.tv_sec) * 1000.0 + (tv1.tv_usec - tv0.tv_usec) / 1000.0;
    g_rx = (uint8_t *)rx;
    g_rw = (uint8_t *)rw;
    g_size = bytes;
    atomic_store(&g_ready, true);
    if (out_rx != NULL) *out_rx = (uint64_t)(uintptr_t)rx;
    if (out_rw != NULL) *out_rw = (uint64_t)(uintptr_t)rw;
    if (out_ms != NULL) *out_ms = ms;
    set_status("OK : %zu Mio prêts en %.0f ms (rx=0x%llx, rw=0x%llx)",
               bytes >> 20, ms,
               (unsigned long long)(uintptr_t)rx,
               (unsigned long long)(uintptr_t)rw);

    /* 5. Détacher : la région RX reste exécutable après le détachement. */
    stik_detach_locked();
    STIK_LOG("débogueur détaché ; région self-JIT conservée");
    return 0;
#endif
}

/* Mode diagnostic « Forcer legacy.js » : un brk #0x69 neutre (x0=0, x1=0).
 * legacy.js répond prepare_memory_region(0,0) = OK, avance pc (P20), puis D.
 * Retour : 1 si la sonde a été servie, 0 sinon (débogueur absent). */
int stik_jit_legacy_roundtrip(void)
{
#if !STIK_HAVE_BRK
    return 0;
#else
    g_expecting_jit_trap = true;
    uint64_t result = stik_brk_legacy_probe();
    g_expecting_jit_trap = false;
    return result != 0 ? 1 : 0;
#endif
}

/* Sonde d'attache (brk #0x69) sous la garde SIGTRAP : retourne 1 si un
 * débogueur attaché (aide JIT + script universal.js) a répondu, 0 sinon.
 * CS_DEBUGGED reste posé pour toute la vie du processus après un premier
 * attachement (JIT des outils, lancement avec JIT, essai précédent) : il ne
 * prouve pas qu'une nouvelle aide JIT est attachée. Appelée avant
 * husk_ios_jit_install_trap_handler() : la garde de ce fichier, installée au
 * chargement du framework, rattrape le brk non servi (pc += 4, x0 = 0). */
int stik_jit_probe_serviced(void)
{
#if !STIK_HAVE_BRK
    return 0;
#else
    g_expecting_jit_trap = true;
    uint64_t result = stik_brk_probe();
    g_expecting_jit_trap = false;
    return result != 0 ? 1 : 0;
#endif
}

/* ------------------------------------ région JIT choisie par l'app (3.8.0) */
/*
 * Le protocole brk #0xf00d accepte une région choisie par l'app : avec
 * x0 = adresse et x1 = taille (x0 ≠ 0), universal.js bénit les pages de
 * cette adresse (prepare_memory_region) et renvoie x0. On alloue donc nous-
 * mêmes deux vues adjacentes — RX à `base`, RW à `base + taille` — puis on
 * demande au débogueur de bénir la vue RX. L'adresse est choisie par l'app
 * (allocation libre), donc l'alias RW est à +256 Mio, à portée d'adrp, alors
 * que la région que le débogueur alloue lui-même (_M) est posée entre deux
 * mappings existants (journal 3.7.0 : rx 0x16fc68000, garde de 16 Kio puis
 * cache partagé, alias RW à 448 Gio → « too far for adrp »).
 * La preuve reste un auto-test sous garde signaux : un stub écrit via l'alias
 * RW est appelé via RX dans la première ET la dernière page de 16 Kio.
 * État distinct de celui du self-JIT (g_rx/g_rw/g_lock) : les deux régions
 * peuvent coexister.
 */
#define TL_REGION_ALIGN    0x4000ull
#define TL_REGION_MAX_ADDR (1ull << 40) /* le helper lit x0 sur 40 bits */

static pthread_mutex_t g_tl_lock = PTHREAD_MUTEX_INITIALIZER;
static uint8_t *g_tl_rx;
static uint8_t *g_tl_rw;
static size_t g_tl_size;
static char g_tl_status[256] = "absente";

static void tl_status(const char *fmt, ...)
{
    char buf[256];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    pthread_mutex_lock(&g_tl_lock);
    strlcpy(g_tl_status, buf, sizeof(g_tl_status));
    pthread_mutex_unlock(&g_tl_lock);
    STIK_LOG("région TL : %s", buf);
}

void *notes_tl_jit_rx(void)
{
    return (void *)g_tl_rx;
}

void *notes_tl_jit_rw(void)
{
    return (void *)g_tl_rw;
}

size_t notes_tl_jit_size(void)
{
    return g_tl_size;
}

const char *notes_tl_jit_status(void)
{
    return g_tl_status;
}

#if STIK_HAVE_BRK
static sigjmp_buf g_tl_jump;
static volatile sig_atomic_t g_tl_running;

static void tl_fault(int sig)
{
    if (g_tl_running) {
        siglongjmp(g_tl_jump, 1);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

/* Écrit le stub (movz w0, #0x5a5a ; ret) via rw, vérifie la relecture via rx,
 * puis l'exécute via rx sous garde SIGBUS/SIGSEGV/SIGILL. */
static bool tl_exec_stub(uint8_t *rx, uint8_t *rw)
{
    static const uint32_t kStub[2] = { 0x52B4B400u, 0xD65F03C0u };
    memcpy(rw, kStub, sizeof(kStub));
    sys_icache_invalidate(rx, sizeof(kStub));
    uint32_t back[2];
    memcpy(back, rx, sizeof(back));
    if (back[0] != kStub[0] || back[1] != kStub[1]) {
        STIK_LOG("auto-test TL : l'alias RX ne reflète pas l'écriture RW (0x%08x 0x%08x)", back[0], back[1]);
        return false;
    }
    struct sigaction sa, ob, os, oi;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = tl_fault;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGBUS, &sa, &ob);
    sigaction(SIGSEGV, &sa, &os);
    sigaction(SIGILL, &sa, &oi);
    g_tl_running = 1;
    bool ok = false;
    if (sigsetjmp(g_tl_jump, 1) == 0) {
        ok = ((int (*)(void))(void *)rx)() == 0x5a5a;
    }
    g_tl_running = 0;
    sigaction(SIGBUS, &ob, NULL);
    sigaction(SIGSEGV, &os, NULL);
    sigaction(SIGILL, &oi, NULL);
    return ok;
}
#endif

/* Retour : 0 = région prête et prouvée (notes_tl_jit_rx/rw/size) ; < 0 =
 * échec, notes_tl_jit_status() dit pourquoi. À appeler hors du fil principal,
 * pendant qu'un débogueur attaché sert les brk (aide JIT). */
int notes_tl_jit_prepare(size_t bytes)
{
    if (bytes == 0 || bytes > (size_t)(1u << 30)) {
        tl_status("taille demandée invalide (%zu octets)", bytes);
        return -1;
    }
    bytes = (bytes + (size_t)TL_REGION_ALIGN - 1) & ~((size_t)TL_REGION_ALIGN - 1);
    pthread_mutex_lock(&g_tl_lock);
    if (g_tl_rx != NULL) {
        pthread_mutex_unlock(&g_tl_lock);
        return 0;
    }
    pthread_mutex_unlock(&g_tl_lock);
#if !STIK_HAVE_BRK
    tl_status("brk #0xf00d indisponible sur cette architecture");
    return -1;
#else
    const vm_size_t span = (vm_size_t)(bytes * 2);
    vm_address_t base = 0;
    kern_return_t kr = vm_allocate(mach_task_self(), &base, span, VM_FLAGS_ANYWHERE);
    if (kr != KERN_SUCCESS) {
        tl_status("vm_allocate(%zu Mio) refusé (%d)", (size_t)(span >> 20), (int)kr);
        return -2;
    }
    if ((uint64_t)base + (uint64_t)span >= TL_REGION_MAX_ADDR) {
        tl_status("adresse %p hors de la plage lisible par le helper (< 1 Tio)", (void *)base);
        vm_deallocate(mach_task_self(), base, span);
        return -2;
    }
    /* 1. Vue RX d'abord : c'est une page déjà exécutable que le débogueur
     *    bénit en y écrivant (un octet par page de 16 Kio). */
    kr = vm_protect(mach_task_self(), base, (vm_size_t)bytes, FALSE, VM_PROT_READ | VM_PROT_EXECUTE);
    if (kr != KERN_SUCCESS) {
        tl_status("vm_protect RX sur %p refusé (%d)", (void *)base, (int)kr);
        vm_deallocate(mach_task_self(), base, span);
        return -3;
    }
    /* 2. Bénédiction par le débogueur : brk #0xf00d, x16=1, x0=base, x1=taille.
     *    universal.js voit x0 ≠ 0, appelle prepare_memory_region(x0, x1) et
     *    renvoie x0. Une autre réponse = brk non servi ou région refusée. */
    STIK_LOG("bénédiction demandée pour %p (%zu Mio, alias RW à %p)", (void *)base, bytes >> 20, (void *)(base + bytes));
    g_expecting_jit_trap = true;
    void *granted = stik_brk_get_jit_mapping((void *)base, bytes);
    g_expecting_jit_trap = false;
    if ((uintptr_t)granted != (uintptr_t)base) {
        tl_status("le débogueur n'a pas bénit %p (réponse %p)", (void *)base, granted);
        vm_deallocate(mach_task_self(), base, span);
        return -4;
    }
    /* 3. Alias RW adjacent : remap des mêmes pages à base + bytes (recouvre la
     *    seconde moitié réservée), puis protection RW. */
    vm_address_t rw = base + bytes;
    vm_prot_t cur = VM_PROT_NONE, max = VM_PROT_NONE;
    kr = vm_remap(mach_task_self(), &rw, (vm_size_t)bytes, 0, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE,
                  mach_task_self(), base, FALSE, &cur, &max, VM_INHERIT_NONE);
    if (kr != KERN_SUCCESS || rw != base + bytes) {
        tl_status("alias RW à %p refusé (vm_remap : %d)", (void *)(base + bytes), (int)kr);
        vm_deallocate(mach_task_self(), base, span);
        return -5;
    }
    kr = vm_protect(mach_task_self(), rw, (vm_size_t)bytes, FALSE, VM_PROT_READ | VM_PROT_WRITE);
    if (kr != KERN_SUCCESS) {
        tl_status("vm_protect RW sur l'alias %p refusé (%d)", (void *)rw, (int)kr);
        vm_deallocate(mach_task_self(), base, span);
        return -5;
    }
    /* 4. Auto-test : première et dernière page de 16 Kio. */
    uint8_t *last_rx = (uint8_t *)(base + bytes - TL_REGION_ALIGN);
    uint8_t *last_rw = (uint8_t *)(rw + bytes - TL_REGION_ALIGN);
    bool first_ok = tl_exec_stub((uint8_t *)base, (uint8_t *)rw);
    bool last_ok = first_ok && tl_exec_stub(last_rx, last_rw);
    if (!first_ok || !last_ok) {
        tl_status("auto-test d'exécution en échec (première page %s, dernière page %s) — pages non exécutables",
                  first_ok ? "OK" : "KO", last_ok ? "OK" : "KO");
        vm_deallocate(mach_task_self(), base, span);
        return -6;
    }
    pthread_mutex_lock(&g_tl_lock);
    g_tl_rx = (uint8_t *)base;
    g_tl_rw = (uint8_t *)rw;
    g_tl_size = bytes;
    pthread_mutex_unlock(&g_tl_lock);
    tl_status("prête : rx=0x%llx rw=0x%llx (%zu Mio, alias à +%zu Mio), auto-test première + dernière page OK",
              (unsigned long long)base, (unsigned long long)rw, bytes >> 20, bytes >> 20);
    return 0;
#endif
}
