/* Threads, locks and condition variables for std/thread, std/sync and
 * std/channel. POSIX threads; on Windows these come from winpthreads. */
#include <pthread.h>
#include <stdlib.h>
#ifdef _WIN32
#include <windows.h>
#else
#include <unistd.h>
#endif

typedef struct {
    pthread_t id;
    int (*run)(void *);
    void *arg;
    int result;
} zinc_thread;

static void *zinc_thread_entry(void *pointer) {
    zinc_thread *thread = pointer;
    thread->result = thread->run(thread->arg);
    return NULL;
}

/* NULL when a thread cannot be started. */
void *zinc_thread_start(int (*run)(void *), void *arg) {
    zinc_thread *thread = malloc(sizeof *thread);
    if (!thread) return NULL;
    thread->run = run;
    thread->arg = arg;
    thread->result = 0;
    if (pthread_create(&thread->id, NULL, zinc_thread_entry, thread) != 0) {
        free(thread);
        return NULL;
    }
    return thread;
}

int zinc_thread_join(void *pointer) {
    zinc_thread *thread = pointer;
    if (!thread) return 0;
    pthread_join(thread->id, NULL);
    int result = thread->result;
    free(thread);
    return result;
}

int zinc_cpu_count(void) {
#ifdef _WIN32
    SYSTEM_INFO info;
    GetSystemInfo(&info);
    return (int)info.dwNumberOfProcessors;
#else
    long count = sysconf(_SC_NPROCESSORS_ONLN);
    return count > 0 ? (int)count : 1;
#endif
}

void *zinc_mutex_new(void) {
    pthread_mutex_t *mutex = malloc(sizeof *mutex);
    if (mutex && pthread_mutex_init(mutex, NULL) != 0) {
        free(mutex);
        return NULL;
    }
    return mutex;
}

int zinc_mutex_lock(void *mutex) { return pthread_mutex_lock(mutex); }
int zinc_mutex_unlock(void *mutex) { return pthread_mutex_unlock(mutex); }

int zinc_mutex_free(void *mutex) {
    if (!mutex) return 0;
    pthread_mutex_destroy(mutex);
    free(mutex);
    return 0;
}

void *zinc_cond_new(void) {
    pthread_cond_t *cond = malloc(sizeof *cond);
    if (cond && pthread_cond_init(cond, NULL) != 0) {
        free(cond);
        return NULL;
    }
    return cond;
}

int zinc_cond_wait(void *cond, void *mutex) { return pthread_cond_wait(cond, mutex); }
int zinc_cond_signal(void *cond) { return pthread_cond_signal(cond); }
int zinc_cond_broadcast(void *cond) { return pthread_cond_broadcast(cond); }

int zinc_cond_free(void *cond) {
    if (!cond) return 0;
    pthread_cond_destroy(cond);
    free(cond);
    return 0;
}
