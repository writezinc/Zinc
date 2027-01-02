/* The sampling profiler of `zinc --profile`. Each Zinc function notes its name
 * on a stack of its thread on the way in; a timer of CPU time looks at that
 * stack, and the program prints where the time went when it exits. */
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>

#define STACK_LIMIT 4096
#define SLOTS 16384

__thread const char *volatile zinc_prof_stack[STACK_LIMIT];
__thread volatile int zinc_prof_depth;

struct entry {
    const char *name;
    long self, total, seen;
};

static struct entry entries[SLOTS];
static long samples, outside;

static struct entry *entry_for(const char *name) {
    unsigned long at = ((unsigned long)name >> 3) % SLOTS;
    for (int tries = 0; tries < SLOTS; tries++, at = (at + 1) % SLOTS) {
        const char *held = __atomic_load_n(&entries[at].name, __ATOMIC_RELAXED);
        if (held == name)
            return &entries[at];
        if (!held) {
            const char *empty = NULL;
            if (__atomic_compare_exchange_n(&entries[at].name, &empty, name, 0,
                                            __ATOMIC_RELAXED, __ATOMIC_RELAXED)
                || empty == name)
                return &entries[at];
        }
    }
    return NULL;
}

static void sample(int signal_number) {
    (void)signal_number;
    long id = __atomic_add_fetch(&samples, 1, __ATOMIC_RELAXED);
    int depth = zinc_prof_depth;
    if (depth > STACK_LIMIT)
        depth = STACK_LIMIT;
    if (depth <= 0) {
        __atomic_add_fetch(&outside, 1, __ATOMIC_RELAXED);
        return;
    }
    for (int i = depth - 1; i >= 0; i--) {
        struct entry *found = entry_for(zinc_prof_stack[i]);
        if (!found)
            continue;
        if (i == depth - 1)
            __atomic_add_fetch(&found->self, 1, __ATOMIC_RELAXED);
        /* A recursive function counts once for each sample. */
        if (__atomic_exchange_n(&found->seen, id, __ATOMIC_RELAXED) != id)
            __atomic_add_fetch(&found->total, 1, __ATOMIC_RELAXED);
    }
}

static int by_self(const void *left, const void *right) {
    const struct entry *a = left, *b = right;
    if (a->self != b->self)
        return a->self < b->self ? 1 : -1;
    if (a->total != b->total)
        return a->total < b->total ? 1 : -1;
    return 0;
}

static void report(void) {
    struct itimerval stop;
    memset(&stop, 0, sizeof stop);
    setitimer(ITIMER_PROF, &stop, NULL);
    if (!samples) {
        fprintf(stderr, "profile: the program ran too briefly to be sampled\n");
        return;
    }
    qsort(entries, SLOTS, sizeof entries[0], by_self);
    fprintf(stderr, "profile: %ld samples of CPU time\n", samples);
    fprintf(stderr, "   self  total  function\n");
    for (int i = 0; i < 40 && entries[i].name; i++)
        fprintf(stderr, " %5.1f%% %5.1f%%  %s\n", 100.0 * entries[i].self / samples,
                100.0 * entries[i].total / samples, entries[i].name);
    if (outside)
        fprintf(stderr, " %5.1f%%         outside Zinc functions\n",
                100.0 * outside / samples);
}

__attribute__((constructor)) static void start(void) {
    struct sigaction action;
    memset(&action, 0, sizeof action);
    action.sa_handler = sample;
    action.sa_flags = SA_RESTART;
    sigaction(SIGPROF, &action, NULL);
    struct itimerval every;
    memset(&every, 0, sizeof every);
    every.it_interval.tv_usec = 1000;
    every.it_value.tv_usec = 1000;
    atexit(report);
    setitimer(ITIMER_PROF, &every, NULL);
}
