// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

#pragma once
#include <stdint.h>
#include <stdbool.h>

void script_arc_install(void);
void script_arc_check_calibration(void);
void script_arc_begin(void);
void script_arc_end(void);
void script_arc_check_dequeue(void);
void script_arc_follow(const void *task, bool has_seed);
void script_arc_follow_one(const void *task, const void *excluded_task);
void script_arc_follow_main_task(const void *task);
void script_arc_finish(void);
void script_arc_follow_timer(void);
void script_arc_validate_sample(unsigned callbacks);
void script_arc_report(const char *route, const char *control, unsigned callbacks);
void script_arc_save_native_key(void);
void script_arc_check_native_key(void);
void script_arc_sink(const void *value);
void script_arc_calibration_calls(void *object, void *ns_object, uint32_t multiplicity);
void script_arc_checkpoint(void);
void script_arc_config_return(void);
void script_arc_watch_park(const void *task, void *observer);
void script_arc_hold_next_entry(void *observer);
void script_arc_release_entry(void);
void script_arc_finish_entry(void);
void script_arc_event_filter_mask_stored(void);
void script_arc_event_filter_mask_taken(void);
void script_arc_capture_reset(void);
void script_arc_capture_pipe(void);
void script_arc_capture_spawn(void);
void script_arc_capture_begin_drain(void);
void script_arc_capture_end_drain(void);
void script_arc_capture_report(const char *route);
void script_arc_batch_reset(void);
void script_arc_batch_checkpoint(unsigned point);
void script_arc_batch_projection(uint32_t roots, uint32_t columns, uint32_t windows);
void script_arc_batch_report(const char *route);
void script_arc_placement_begin(void);
void script_arc_placement_end(void);
void script_arc_placement_submit(bool enabled);
void script_arc_placement_suspend(void);
void script_arc_placement_external_begin(unsigned call);
void script_arc_placement_external_end(void);
void script_arc_placement_warmup(void);
bool script_arc_placement_frame_mailbox(unsigned count, bool is_parked);
bool script_arc_placement_skylight(unsigned count);
void script_arc_placement_report(const char *route);
