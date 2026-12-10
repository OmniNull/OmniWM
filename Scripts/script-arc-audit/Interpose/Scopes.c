// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

#include "ScriptARCCounters.h"
#include "Counters.h"
#include "Foreign.h"
#include <dispatch/dispatch.h>
#include <inttypes.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern void *swift_task_getCurrent(void);
extern void *swift_retain_n(void *, uint32_t);
extern void swift_release_n(void *, uint32_t);

enum phase { producer, dequeue, config, completion, phase_count };
static const char *const phase_names[] = {"producer", "dequeue", "config", "completion"};
struct sample {
    arc_audit_counts swift;
    uint64_t foreign[foreign_count];
    uint64_t vm;
    uint64_t filter_masks_stored;
    uint64_t filter_masks_taken;
};
static struct capture_counts {
    uint64_t pipes;
    uint64_t spawned;
    uint64_t drains;
    unsigned active_drains;
    struct sample drain;
} capture;
static pthread_mutex_t capture_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_once_t capture_key_once = PTHREAD_ONCE_INIT;
static pthread_key_t capture_key;
static _Atomic bool capture_enabled;
static _Thread_local struct sample capture_scope;
static struct sample samples[phase_count], native_key;
enum batch_point { batch_begin, batch_eligible, batch_projected, batch_current, batch_end, batch_point_count };
static struct {
    struct sample snapshots[batch_point_count];
    unsigned reached;
    uint32_t roots;
    uint32_t columns;
    uint32_t windows;
} batch;
static struct {
    bool enabled;
    bool is_external;
    bool submitting;
    unsigned calls[4];
    unsigned frame_targets;
    unsigned park_targets;
    unsigned positions;
    unsigned warmups;
} placement;
static _Atomic bool producing, skipping_seed, resumed;
static _Atomic(const void *) worker;
static _Atomic(const void *) excluded_worker;
static _Atomic unsigned excluded_entries;
static _Atomic(const void *) main_producer_task;
static unsigned seed_entries, expected_seeds, wake_count;
static bool followed;
static uint64_t wake_retains, wake_releases;
static void *park_observer;
static const void *observed_task;
static bool notifying_main_observer;
extern __attribute__((swiftcall)) void swift_continuation_throwingResume(void *);

static void require(bool passed, const char *reason) {
    if (!passed) {
        fprintf(stderr, "script-arc-audit: %s\n", reason);
        exit(EXIT_FAILURE);
    }
}

static bool is_producing(void) {
    if (atomic_load_explicit(&producing, memory_order_relaxed)) return true;
    const void *task = atomic_load_explicit(&main_producer_task, memory_order_relaxed);
    return task && task == swift_task_getCurrent();
}

static struct sample *current(void) {
    if (atomic_load_explicit(&capture_enabled, memory_order_acquire)) {
        struct sample *drain = pthread_getspecific(capture_key);
        if (drain) return drain;
    }
    bool on_main = pthread_main_np();
    if (on_main && (notifying_main_observer || placement.is_external)) return NULL;
    if (on_main && is_producing()) return &samples[producer];
    const void *task = atomic_load_explicit(&worker, memory_order_acquire);
    if (!task || swift_task_getCurrent() != task || atomic_load(&skipping_seed)) return NULL;
    if (!on_main) return &samples[config];
    return &samples[atomic_load(&resumed) ? completion : dequeue];
}

static arc_audit_counts *swift_scope(void) {
    struct sample *s = current();
    return s ? &s->swift : NULL;
}

void script_arc_foreign(enum script_foreign_call call) { script_arc_foreign_n(call, 1); }

void script_arc_foreign_n(enum script_foreign_call call, unsigned n) {
    struct sample *s = current();
    if (s) s->foreign[call] += n;
}

void script_arc_check_dequeue(void) {
    if (!atomic_load_explicit(&skipping_seed, memory_order_relaxed) || !atomic_load(&resumed)) return;
    if (!pthread_main_np() || swift_task_getCurrent() != atomic_load(&worker)) return;
    atomic_store(&resumed, false);
    atomic_store(&skipping_seed, false);
}

static _Atomic(void *) blocked_entry_observer;
static dispatch_semaphore_t entry_permission;

void script_arc_hold_next_entry(void *observer) {
    require(pthread_main_np() && !entry_permission, "overlapping callback lifetime probes");
    entry_permission = dispatch_semaphore_create(0);
    atomic_store(&blocked_entry_observer, observer);
}

void script_arc_release_entry(void) {
    require(pthread_main_np() && !atomic_load(&blocked_entry_observer), "worker did not reach the VM");
    dispatch_semaphore_signal(entry_permission);
}

void script_arc_finish_entry(void) {
    dispatch_release(entry_permission);
    entry_permission = NULL;
}

void script_arc_vm_entry(void) {
    void *observer = atomic_exchange(&blocked_entry_observer, NULL);
    if (observer) {
        require(!pthread_main_np(), "blocked config invocation entered on main");
        swift_continuation_throwingResume(observer);
        dispatch_semaphore_wait(entry_permission, DISPATCH_TIME_FOREVER);
    }
    const void *task = atomic_load(&worker);
    if (task) {
        const void *current_task = swift_task_getCurrent();
        const void *excluded_task = atomic_load(&excluded_worker);
        if (excluded_task && current_task == excluded_task) {
            require(!pthread_main_np(), "other config worker entered on main");
            atomic_fetch_add(&excluded_entries, 1);
            return;
        }
        require(task == current_task && !pthread_main_np(), "VM entered outside the config worker");
        atomic_store(&resumed, true);
        if (atomic_load(&skipping_seed)) {
            seed_entries++;
            return;
        }
    }
    struct sample *s = current();
    if (s) s->vm++;
}

void script_arc_watch_park(const void *task, void *observer) {
    require(pthread_main_np() && task && !park_observer, "overlapping park observations");
    observed_task = task;
    park_observer = observer;
}

void script_arc_observe_park(void) {
    if (!pthread_main_np() || !park_observer || swift_task_getCurrent() != observed_task) return;
    void *observer = park_observer;
    park_observer = NULL;
    observed_task = NULL;
    notifying_main_observer = true;
    swift_continuation_throwingResume(observer);
    notifying_main_observer = false;
}

void script_arc_record_wake(void (*resume)(void *), void *continuation) {
    if (!pthread_main_np() || !is_producing()) { resume(continuation); return; }
    arc_audit_counts before = samples[producer].swift;
    resume(continuation);
    wake_count++;
    wake_retains += samples[producer].swift.retains - before.retains;
    wake_releases += samples[producer].swift.releases - before.releases;
}

void script_arc_install(void) { arc_audit_install_scoped(swift_scope); }

static void reset_sample(void) {
    require(!atomic_load(&worker) && !atomic_load(&producing) && !atomic_load(&main_producer_task), "overlapping workloads");
    memset(samples, 0, sizeof(samples));
    seed_entries = expected_seeds = wake_count = 0;
    wake_retains = wake_releases = 0;
    followed = false;
    atomic_store(&resumed, false);
}

void script_arc_begin(void) {
    reset_sample();
    atomic_store(&producing, true);
}

void script_arc_end(void) { atomic_store(&producing, false); }

void script_arc_follow(const void *task, bool has_seed) {
    require(task != NULL && !atomic_load(&producing), "missing worker or open producer scope");
    followed = true;
    expected_seeds = has_seed ? 1 : 0;
    atomic_store(&skipping_seed, has_seed);
    atomic_store(&worker, task);
}

void script_arc_follow_one(const void *task, const void *excluded_task) {
    require(excluded_task && task != excluded_task && !atomic_load(&excluded_worker), "invalid second config worker");
    atomic_store(&excluded_entries, 0);
    atomic_store(&excluded_worker, excluded_task);
    script_arc_follow(task, false);
}

void script_arc_follow_main_task(const void *task) {
    require(pthread_main_np() && task && !atomic_load(&producing) && !atomic_load(&main_producer_task),
            "missing or overlapping producer task");
    atomic_store_explicit(&main_producer_task, task, memory_order_relaxed);
}

void script_arc_follow_timer(void) {
    require(!pthread_main_np(), "timer clock ticked on main");
    reset_sample();
    script_arc_follow(swift_task_getCurrent(), false);
}

void script_arc_finish(void) {
    require(!park_observer, "worker did not park");
    atomic_store(&worker, NULL);
    if (atomic_exchange(&excluded_worker, NULL)) {
        require(atomic_load(&excluded_entries) == 1, "other config worker did not process one callback");
    }
    atomic_store_explicit(&main_producer_task, NULL, memory_order_relaxed);
    require(seed_entries == expected_seeds && !atomic_load(&skipping_seed), "busy-worker seed never handed off to the measured key");
}

void script_arc_sink(const void *value) {
    __asm__ volatile("" : : "r"(value) : "memory");
}

void script_arc_check_weighted(void *object, uint32_t multiplicity) {
    arc_audit_counts *s = swift_scope();
    require(s != NULL && multiplicity > 1, "weighted calibration needs a live scope and multiple references");
    uint64_t retains = s->retains, releases = s->releases;
    swift_release_n(swift_retain_n(object, multiplicity), multiplicity);
    require(s->retains - retains == multiplicity && s->releases - releases == multiplicity,
            "Swift _n hook lost its multiplicity");
}

void script_arc_config_return(void) {
    require(current() == &samples[config], "calibration did not reach the worker executor");
    atomic_store(&resumed, true);
}

void script_arc_check_calibration(void) {
    for (enum phase p = producer; p < phase_count; p++) {
        struct sample *s = &samples[p];
        require(s->swift.retains && s->swift.releases && s->swift.allocations && s->swift.mallocs,
                "Swift ownership or allocator hooks missed calibration");
        for (unsigned i = 0; i < foreign_count; i++) {
            if (!s->foreign[i]) {
                fprintf(stderr, "script-arc-audit: foreign import %u missed calibration in %s\n", i, phase_names[p]);
                exit(EXIT_FAILURE);
            }
        }
    }
}

void script_arc_save_native_key(void) { native_key = samples[producer]; }

void script_arc_check_native_key(void) {
    require(memcmp(&native_key, &samples[producer], sizeof(native_key)) == 0,
            "plain script and Settings keys must cost exactly the same through the matched handler");
}

void script_arc_event_filter_mask_stored(void) {
    struct sample *s = current();
    if (s) s->filter_masks_stored++;
}

void script_arc_event_filter_mask_taken(void) {
    struct sample *s = current();
    if (s) s->filter_masks_taken++;
}

static void create_capture_key(void) {
    require(pthread_key_create(&capture_key, NULL) == 0, "could not create capture drain scope");
}

void script_arc_capture_reset(void) {
    pthread_once(&capture_key_once, create_capture_key);
    pthread_mutex_lock(&capture_lock);
    require(!capture.active_drains, "reset while capture drains are active");
    memset(&capture, 0, sizeof(capture));
    atomic_store_explicit(&capture_enabled, true, memory_order_release);
    pthread_mutex_unlock(&capture_lock);
}

void script_arc_capture_pipe(void) {
    pthread_mutex_lock(&capture_lock);
    if (atomic_load_explicit(&capture_enabled, memory_order_relaxed)) capture.pipes++;
    pthread_mutex_unlock(&capture_lock);
}

void script_arc_capture_spawn(void) {
    pthread_mutex_lock(&capture_lock);
    if (atomic_load_explicit(&capture_enabled, memory_order_relaxed)) capture.spawned++;
    pthread_mutex_unlock(&capture_lock);
}

void script_arc_capture_begin_drain(void) {
    pthread_mutex_lock(&capture_lock);
    bool enabled = atomic_load_explicit(&capture_enabled, memory_order_relaxed);
    if (enabled) capture.active_drains++;
    pthread_mutex_unlock(&capture_lock);
    if (!enabled) return;
    require(!pthread_getspecific(capture_key), "nested capture drain scope");
    memset(&capture_scope, 0, sizeof(capture_scope));
    require(pthread_setspecific(capture_key, &capture_scope) == 0, "could not enter capture drain scope");
}

void script_arc_capture_end_drain(void) {
    if (!atomic_load_explicit(&capture_enabled, memory_order_acquire)) return;
    struct sample *drain = pthread_getspecific(capture_key);
    if (!drain) return;
    require(pthread_setspecific(capture_key, NULL) == 0, "could not exit capture drain scope");
    pthread_mutex_lock(&capture_lock);
    capture.active_drains--;
    capture.drains++;
    capture.drain.swift.retains += drain->swift.retains;
    capture.drain.swift.releases += drain->swift.releases;
    capture.drain.swift.allocations += drain->swift.allocations;
    capture.drain.swift.mallocs += drain->swift.mallocs;
    for (unsigned i = 0; i < foreign_count; i++) capture.drain.foreign[i] += drain->foreign[i];
    pthread_mutex_unlock(&capture_lock);
}

void script_arc_capture_report(const char *route) {
    pthread_mutex_lock(&capture_lock);
    require(!capture.active_drains, "report while capture drains are active");
    atomic_store_explicit(&capture_enabled, false, memory_order_release);
    struct capture_counts result = capture;
    pthread_mutex_unlock(&capture_lock);
    printf("process/%s pipes=%" PRIu64 " spawned=%" PRIu64 " drains=%" PRIu64
           " retains=%" PRIu64 " releases=%" PRIu64 " objects=%" PRIu64 " mallocs=%" PRIu64 " foreign=",
           route, result.pipes, result.spawned, result.drains, result.drain.swift.retains,
           result.drain.swift.releases, result.drain.swift.allocations, result.drain.swift.mallocs);
    for (unsigned i = 0; i < foreign_count; i++) {
        printf("%s%" PRIu64, i ? "," : "", result.drain.foreign[i]);
    }
    printf("\n");
}

void script_arc_batch_reset(void) {
    require(pthread_main_np() && !atomic_load(&worker), "reset while following a batch callback");
    memset(&batch, 0, sizeof(batch));
}

void script_arc_batch_checkpoint(unsigned point) {
    struct sample *s = current();
    if (s != &samples[completion]) return;
    require(point < batch_point_count, "invalid batch checkpoint");
    unsigned expected = (1u << point) - 1;
    bool closes = point == batch_end && batch.reached && batch.reached < (1u << batch_end);
    require(batch.reached == expected || closes, "repeated or unordered batch checkpoint");
    batch.snapshots[point] = *s;
    batch.reached |= 1u << point;
}

void script_arc_batch_projection(uint32_t roots, uint32_t columns, uint32_t windows) {
    if (current() != &samples[completion]) return;
    require(batch.reached == (1u << batch_projected) - 1, "projection outside batch planning");
    batch.roots += roots;
    batch.columns += columns;
    batch.windows += windows;
}

void script_arc_batch_report(const char *route) {
    static const char *const names[] = {"eligibility", "projection", "staleness", "application"};
    require(pthread_main_np() && !atomic_load(&worker), "report before batch worker parked");
    require(!batch.reached || (batch.reached & (1u << batch_end)), "batch did not exit its transaction");
    printf("batch-work/%s checkpoints=%u roots=%" PRIu32 " columns=%" PRIu32 " windows=%" PRIu32 "\n",
           route, batch.reached, batch.roots, batch.columns, batch.windows);
    unsigned begin = batch_begin;
    for (unsigned end = batch_eligible; end < batch_point_count; ++end) {
        if (!(batch.reached & (1u << end))) continue;
        const struct sample *a = &batch.snapshots[begin];
        const struct sample *b = &batch.snapshots[end];
        printf("batch-cost/%s %s %" PRIu64 " %" PRIu64 " %" PRIu64 " %" PRIu64,
               route, names[begin], b->swift.retains - a->swift.retains, b->swift.releases - a->swift.releases,
               b->swift.allocations - a->swift.allocations, b->swift.mallocs - a->swift.mallocs);
        for (unsigned i = 0; i < foreign_count; ++i) printf(" %" PRIu64, b->foreign[i] - a->foreign[i]);
        printf(" %" PRIu64 "\n", b->vm - a->vm);
        begin = end;
    }
}

void script_arc_placement_begin(void) {
    require(pthread_main_np() && !placement.enabled, "overlapping placement workload");
    memset(&placement, 0, sizeof(placement));
    placement.enabled = true;
}

void script_arc_placement_end(void) {
    require(pthread_main_np() && placement.enabled && !placement.is_external && !placement.submitting,
            "incomplete placement workload");
    placement.enabled = false;
}

void script_arc_placement_submit(bool enabled) {
    require(pthread_main_np() && placement.enabled && placement.submitting != enabled,
            "unbalanced placement submission");
    placement.submitting = enabled;
}

void script_arc_placement_suspend(void) {
    if (!pthread_main_np() || !placement.enabled) return;
    require(!placement.is_external, "overlapping placement external scope");
    placement.is_external = true;
}

void script_arc_placement_external_begin(unsigned call) {
    if (!pthread_main_np() || !placement.enabled) return;
    require(call < sizeof(placement.calls) / sizeof(placement.calls[0]), "invalid placement external call");
    script_arc_placement_suspend();
    placement.calls[call]++;
}

void script_arc_placement_external_end(void) {
    if (!pthread_main_np() || !placement.enabled) return;
    require(placement.is_external, "placement external scope not active");
    placement.is_external = false;
}

void script_arc_placement_warmup(void) {
    if (pthread_main_np() && placement.enabled) placement.warmups++;
}

bool script_arc_placement_frame_mailbox(unsigned count, bool is_parked) {
    if (!pthread_main_np() || !placement.submitting) return false;
    if (is_parked) placement.park_targets += count;
    else placement.frame_targets += count;
    return true;
}

bool script_arc_placement_skylight(unsigned count) {
    if (!pthread_main_np() || !placement.submitting) return false;
    placement.positions += count;
    return true;
}

void script_arc_placement_report(const char *route) {
    require(pthread_main_np() && placement.enabled && !placement.submitting, "missing placement workload");
    require(placement.frame_targets > 0, "missing ordinary placement frame submission");
    printf("placement-platform/%s prepare-pid=%u application=%u minimized=%u track-pid=%u"
           " warmups=%u frames=%u park=%u positions=%u\n", route,
           placement.calls[0], placement.calls[1], placement.calls[2], placement.calls[3],
           placement.warmups, placement.frame_targets, placement.park_targets, placement.positions);
}

void script_arc_validate_sample(unsigned callbacks) {
    require(samples[producer].vm == 0 && samples[dequeue].vm == 0 && samples[completion].vm == 0,
            "main entered the config VM");
    require(samples[config].vm == callbacks, "delivered callback count differs from accepted work");
    if (followed || callbacks) return;
    struct sample empty = {0};
    for (enum phase p = dequeue; p < phase_count; p++) {
        require(memcmp(&empty, &samples[p], sizeof(empty)) == 0, "native control scheduled script work");
    }
}

void script_arc_report(const char *route, const char *control, unsigned callbacks) {
    script_arc_validate_sample(callbacks);
    if (!strcmp(route, "key/idle") || !strcmp(route, "key/busy"))
        printf("wake/%s resumes=%u retains=%" PRIu64 " releases=%" PRIu64 "\n", route, wake_count, wake_retains, wake_releases);
    bool filter_probe = !strncmp(route, "filter/", sizeof("filter/") - 1);
    if (filter_probe)
        printf("masks/%s stored=%" PRIu64 " taken=%" PRIu64 "\n", route,
               samples[producer].filter_masks_stored, samples[dequeue].filter_masks_taken);
    for (enum phase p = producer; p < phase_count; p++) {
        struct sample *s = &samples[p];
        if (filter_probe)
            require((p == producer || !s->filter_masks_stored) && (p == dequeue || !s->filter_masks_taken),
                    "sample filter mask transferred outside producer or dequeue");
        printf("%-20s %-17s %-10s %5" PRIu64 " %5" PRIu64 " %3" PRIu64 " %4" PRIu64,
               route, control, phase_names[p], s->swift.retains, s->swift.releases, s->swift.allocations, s->swift.mallocs);
        for (unsigned i = 0; i < foreign_count; i++) printf(" %3" PRIu64, s->foreign[i]);
        printf(" %2" PRIu64 "\n", s->vm);
    }
}

void script_arc_checkpoint(void) { __asm__ volatile("" : : : "memory"); }
