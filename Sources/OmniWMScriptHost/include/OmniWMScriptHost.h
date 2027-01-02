// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

#ifndef OMNIWM_SCRIPT_HOST_H
#define OMNIWM_SCRIPT_HOST_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
#define OMNI_NOEXCEPT noexcept
extern "C" {
#else
#define OMNI_NOEXCEPT
#endif

typedef struct omni_vm omni_vm;
typedef struct omni_instance omni_instance;

typedef enum omni_status {
    OMNI_OK = 0,
    OMNI_ERR_COMPILE = 1,
    OMNI_ERR_RUNTIME = 2,
    OMNI_ERR_MEMORY = 3,
    OMNI_ERR_TIMEOUT = 4,
    OMNI_ERR_REENTRANT = 5,
    OMNI_ERR_INTERNAL = 6,
    OMNI_ERR_COMPONENT = 7,
    OMNI_ERR_STALE_ACTION = 8,
    OMNI_ERR_RELOAD_REQUIRED = 9
} omni_status;

#define OMNI_WIRE_MAGIC 0x4F4D5731u
#define OMNI_WIRE_AUDIO 0x1u
#define OMNI_DEPS_BAR_STYLE 0x8000000000000000ull
#define OMNI_ACTION_HANDLER 0x80000000u
#define OMNI_ACTION_POPOUT 0x40000000u
#define OMNI_NODE_OPENS_POPOUT 0x1u
#define OMNI_NODE_MENU 0x2u
#define OMNI_NODE_PREVIEW 0x4u
#define OMNI_NODE_DRAG 0x8u
#define OMNI_NODE_DROP 0x100u
#define OMNI_NODE_SCROLL 0x200u
#define OMNI_NODE_ICON_WINDOW 0x400u
#define OMNI_NODE_ICON_PID 0x800u
#define OMNI_NODE_ICON_MASK 0xC00u
#define OMNI_NODE_MATERIAL_SHIFT 12u
#define OMNI_NODE_MATERIAL_MASK 0xF000u
#define OMNI_MATERIAL_POPOVER 7u
#define OMNI_MATERIAL_GLASS 8u
#define OMNI_MATERIAL_CLEAR 9u
#define OMNI_NODE_OPTION_BRIDGE 0x1u
#define OMNI_NODE_OPTION_MASK 0x2u
#define OMNI_NODE_OPTION_EVEN_ODD 0x4u
#define OMNI_NODE_OPTION_ATTACH 0x8u
#define OMNI_NODE_OPTION_LOOP_PAUSED 0x10u
#define OMNI_NODE_OPTION_TRAIL 0x20u
#define OMNI_NODE_OPTION_AUDIO 0x40u
#define OMNI_NODE_OPTION_NO_FOCUS_RING 0x80u
#define OMNI_NODE_BEHAVIOR_DECORATIVE 0x1u
#define OMNI_NODE_BEHAVIOR_GLASS_HIT_DISABLED 0x20u
#define OMNI_NODE_BEHAVIOR_GLASS_GRADIENT 0x40u
#define OMNI_NODE_BEHAVIOR_GLASS_FIXED_RADIUS 0x80u
#define OMNI_NODE_BEHAVIOR_INPUT_READ_ONLY 0x100u
#define OMNI_NODE_BEHAVIOR_INPUT_NO_WRAP 0x200u
#define OMNI_NODE_MARQUEE 0x400u
#define OMNI_NODE_BEHAVIOR_NO_FONT_SMOOTHING 0x800u
#define OMNI_NODE_BEHAVIOR_WRAP 0x1000u
#define OMNI_NODE_BEHAVIOR_STRETCH 0x2000u
#define OMNI_NODE_EMPTY_PLACES_SHIFT 16u
#define OMNI_NODE_EMPTY_PLACES_MASK 0x1FFF0000u
#define OMNI_NODE_ALIGN_SHIFT 4u
#define OMNI_NODE_ALIGN_MASK 0xF0u
#define OMNI_ACTION_HISTORY 4u
#define OMNI_STYLE_BASE_MASK 0x7u
#define OMNI_STYLE_WEIGHT_SHIFT 3u
#define OMNI_STYLE_WEIGHT_MASK 0x78u
#define OMNI_STYLE_FILLED 0x80u
#define OMNI_STYLE_QUARTER 0x100u
#define OMNI_STYLE_FONT_SHIFT 9u
#define OMNI_STYLE_FONT_MASK 0xFE00u
#define OMNI_STYLE_FONT_CUSTOM 1u
#define OMNI_FONT_NAME_LIMIT 255u
#define OMNI_PROBLEM_LIMIT 16u
#define OMNI_PROBLEM_QUOTE_LIMIT 64u
#define OMNI_GLASS_SHAPE_LIMIT 64u
#define OMNI_STYLE_SIZE_SHIFT 16u

typedef enum omni_value_tag {
    OMNI_VALUE_NIL = 0,
    OMNI_VALUE_FALSE = 1,
    OMNI_VALUE_TRUE = 2,
    OMNI_VALUE_NUMBER = 3,
    OMNI_VALUE_STRING = 4,
    OMNI_VALUE_ARRAY = 5,
    OMNI_VALUE_MAP = 6
} omni_value_tag;

typedef enum omni_view {
    OMNI_VIEW_BAR = 0,
    OMNI_VIEW_POPOUT = 1,
    OMNI_VIEW_WINDOW = 2,
    OMNI_VIEW_NONE = 3
} omni_view;

typedef enum omni_message_kind {
    OMNI_MESSAGE_REQUEST = 0,
    OMNI_MESSAGE_LOG = 1
} omni_message_kind;

typedef struct omni_desktop_anchor {
    uint64_t epoch;
    uint64_t unit;
    uint64_t key;
} omni_desktop_anchor;

typedef struct omni_anchor_step {
    uint64_t key;
    uint32_t child;
    uint32_t kind;
} omni_anchor_step;

typedef struct omni_wire_header {
    uint32_t magic;
    uint32_t node_count;
    uint32_t string_count;
    uint32_t flags;
    uint64_t deps;
    uint32_t epoch;
} omni_wire_header;

typedef struct omni_wire_node {
    uint8_t kind;
    uint8_t axis;
    uint8_t center_cross;
    uint8_t motion;
    int32_t subtree_end;
    uint64_t key;
    float width;
    float height;
    float grow;
    float gap;
    float padding[4];
    int16_t letter_spacing;
    uint16_t line_height;
    uint32_t fill;
    uint32_t stroke;
    float stroke_width;
    float corner_radius;
    float opacity;
    uint32_t text;
    uint32_t reserve;
    uint32_t color;
    uint32_t rate;
    uint32_t series;
    uint16_t style;
    uint16_t flags;
    uint32_t action;
    uint32_t hover;
    uint16_t fill_role;
    uint16_t stroke_role;
    uint16_t color_role;
    uint16_t hover_role;
    float params[4];
    uint32_t target;
    float dx;
    float dy;
    float scale;
    float shadow_radius;
    uint32_t shadow;
    uint16_t shadow_role;
    uint8_t hover_motion;
    uint8_t hover_material;
    uint32_t secondary_action;
    uint32_t scroll_action;
    float max_width;
    uint32_t icon_ref;
    uint32_t placeholder;
    float hover_scale;
    float hover_opacity;
    uint32_t help;
    uint8_t lines;
    uint8_t options;
    uint8_t enter_from;
    uint8_t enter_to;
    float open_duration;
    float close_duration;
    float enter_opacity;
    float enter_scale;
    float enter_dx;
    float enter_dy;
    uint8_t enter_curve;
    uint8_t motion_curve;
    uint16_t text_size;
    uint32_t enter_path;
    float view_box[4];
    uint32_t enter_curve_ref;
    uint32_t motion_curve_ref;
    float enter_stretch;
    float rotate;
    uint32_t loop;
    float speed;
    uint32_t hover_action;
    uint32_t press_action;
    uint32_t gesture_action;
    uint32_t key_action;
    uint32_t outside_press_action;
    uint32_t keys;
    float press_scale;
    float press_opacity;
    uint32_t press_fill;
    uint32_t press_motion_curve_ref;
    float hover_delay;
    float hover_grace;
    float gesture_threshold;
    float gesture_lock_distance;
    float gesture_dominance;
    float gesture_commit_distance;
    float gesture_commit_velocity;
    uint16_t press_fill_role;
    uint8_t press_motion;
    uint8_t press_motion_curve;
    uint8_t gesture_axis;
    uint8_t gesture_source;
    uint8_t gesture_direction;
    uint8_t input_flags;
    uint32_t appear;
    uint32_t exit;
    uint32_t gesture_track;
    uint32_t input_commit_action;
    uint32_t input_cancel_action;
    uint32_t input_focus_action;
    uint32_t input_max_length;
    uint32_t resource_image_ref;
    float thumbnail;
    uint32_t resource_drop_action;
    uint32_t resource_hover_action;
    uint32_t resource_accepts;
    uint32_t texture_ref;
    uint32_t resource_drag_ref;
    uint32_t resource_drag_action;
    float blur_radius;
    float saturation;
    uint32_t manipulation_commit;
    uint32_t effect_ref;
    uint32_t behavior_flags;
    uint32_t manipulation_follow;
    uint32_t reveal;
    uint32_t morph;
    uint64_t shape_follow;
    uint32_t pulse;
    uint32_t gradient_from;
    uint32_t gradient_to;
    uint16_t gradient_from_role;
    uint16_t gradient_to_role;
    float shadow_offset_x;
    float shadow_offset_y;
} omni_wire_node;

#define OMNI_RESOURCE_ACCEPT_FILE 0x1u
#define OMNI_RESOURCE_ACCEPT_URL 0x2u
#define OMNI_RESOURCE_ACCEPT_TEXT 0x4u
#define OMNI_RESOURCE_ACCEPT_IMAGE 0x8u

#define OMNI_INPUT_FOCUSABLE 0x1u
#define OMNI_INPUT_MOMENTUM_DELIVER 0x2u
#define OMNI_INPUT_GESTURE_ALL 0x4u
#define OMNI_INPUT_PRESS_FILL 0x8u
#define OMNI_INPUT_PRESS_SCALE 0x10u
#define OMNI_INPUT_MULTILINE 0x20u
#define OMNI_INPUT_FOCUS_PRESENT 0x40u
#define OMNI_INPUT_FOCUS_VALUE 0x80u

#define OMNI_CURVE_CUSTOM 255u

#define OMNI_FORMAT_NUMBER 0u
#define OMNI_FORMAT_PERCENT 1u
#define OMNI_FORMAT_MEMORY 2u
#define OMNI_FORMAT_FILE 3u
#define OMNI_FORMAT_DATE 4u
#define OMNI_FORMAT_OFFSET 5u

typedef size_t (*omni_formatter)(void *context, uint8_t kind, double value, int32_t digits, const char *pattern, size_t pattern_length, const char *zone, size_t zone_length, char *out, size_t capacity);

typedef void (*omni_measurer)(void *context, const char *text, size_t length, uint32_t style, int16_t letter_spacing, uint16_t line_height, float max_width, uint8_t lines, float *width, float *height);

typedef struct omni_wire_string {
    uint32_t id;
    uint32_t length;
} omni_wire_string;

typedef struct omni_render_stats {
    uint64_t cpu_ns;
    uint64_t encode_cpu_ns;
    uint64_t deps;
    uint32_t new_strings;
    uint32_t changed;
} omni_render_stats;

#define OMNI_CONFIG_DECLARATION_LIMIT 4096u
#define OMNI_CONFIG_BYTE_LIMIT 1048576u

typedef struct omni_config_span {
    const char *data;
    size_t length;
} omni_config_span;

#define OMNI_CONFIG_MAX_SAFE_INTEGER 9007199254740991ULL

typedef struct omni_config_word {
    omni_config_span text;
    uint64_t selector;
    double number;
    bool numeric;
} omni_config_word;

typedef uint32_t (*omni_settings_field)(void *context, uint32_t parent, omni_config_span key,
    size_t begin, size_t end, uint32_t line, bool literal, bool record);
typedef void (*omni_settings_formula)(void *context, uint32_t field, size_t begin, size_t end, uint32_t line);
typedef struct omni_settings_item {
    omni_config_span key;
    size_t begin, value_begin, end, separator;
    size_t list_position, index_begin, index_end;
} omni_settings_item;
typedef void (*omni_settings_constructor)(void *context, uint32_t field, size_t begin, size_t end,
    const omni_settings_item *items, size_t count);
typedef void (*omni_settings_comment)(void *context, size_t begin, size_t end);
typedef void (*omni_settings_return_site)(void *context, size_t begin, size_t end, uint32_t line, size_t insertion);
typedef void (*omni_settings_table)(void *context, const uint8_t *json, size_t length);

#define OMNI_CONFIG_MODULE_LIMIT 64u
#define OMNI_CONFIG_ERROR_CAPACITY 1024u
#define OMNI_CONFIG_COMMAND_LIMIT 64u
#define OMNI_CONFIG_LAUNCH_JOB_LIMIT 4u
#define OMNI_CONFIG_ARGC_LIMIT 64u
#define OMNI_CONFIG_GATHER_LIMIT 64u
#define OMNI_CONFIG_RULE_PASS_THROUGH_LIMIT 64u
#define OMNI_CONFIG_RULE_CHORD_BYTE_LIMIT 256u
#define OMNI_CONFIG_PLACEMENT_LIMIT 32u
#define OMNI_CONFIG_FOCUS_POLICY_LIMIT 32u
#define OMNI_CONFIG_PLACEMENT_NAME_BYTE_LIMIT 255u
#define OMNI_CONFIG_PLACEMENT_COLUMN_COUNT_LIMIT 2147483647
#define OMNI_CONFIG_ARG_BYTE_LIMIT 4096u
#define OMNI_CONFIG_ARGV_BYTE_LIMIT 32768u
#define OMNI_CONFIG_BUNDLE_BYTE_LIMIT 255u
#define OMNI_CONFIG_NOTICE_BYTE_LIMIT 512u
#define OMNI_CONFIG_TIMER_LIMIT 16u
#define OMNI_CONFIG_TIMER_MINIMUM_SECONDS 1u
#define OMNI_CONFIG_READ_WORKSPACE_WINDOWS 1u
#define OMNI_CONFIG_READ_WINDOWS 2u
#define OMNI_CONFIG_READ_WORKSPACES 4u
#define OMNI_CONFIG_READ_MONITORS 8u
#define OMNI_CONFIG_READ_PLACEMENT 16u
#define OMNI_CONFIG_READ_FOCUS_TARGET 32u
#define OMNI_CONFIG_READ_LISTS 63u
#define OMNI_CONFIG_READ_FRAME_SHIFT 6u
#define OMNI_CONFIG_READ_WORKSPACE_WINDOW_FRAMES 64u
#define OMNI_CONFIG_READ_WINDOW_FRAMES 128u
#define OMNI_CONFIG_READ_MONITOR_FRAMES 512u
#define OMNI_CONFIG_READ_DWINDLE 4096u
#define OMNI_CONFIG_READ_COLUMN_SHIFT 13u
#define OMNI_CONFIG_READ_WORKSPACE_WINDOW_COLUMNS 8192u
#define OMNI_CONFIG_READ_WINDOW_COLUMNS 16384u

#define OMNI_CONFIG_READ_DETAIL_SHIFT 16u
#define OMNI_CONFIG_READ_WORKSPACE_WINDOW_DETAILS (1u << 16)
#define OMNI_CONFIG_READ_WINDOW_DETAILS (1u << 17)
#define OMNI_CONFIG_READ_WORKSPACE_DETAILS (1u << 18)
#define OMNI_CONFIG_READ_MONITOR_DETAILS (1u << 19)
#define OMNI_CONFIG_READ_APPS (1u << 20)
#define OMNI_CONFIG_READ_WORKSPACE_BAR (1u << 21)
#define OMNI_CONFIG_READ_RULES (1u << 22)
#define OMNI_CONFIG_READ_SHELL (1u << 23)
#define OMNI_CONFIG_READ_MARKS (1u << 24)
#define OMNI_CONFIG_READ_INACTIVE_DIMMING (1u << 25)
#define OMNI_CONFIG_READ_TOPMOST (1u << 26)

#define OMNI_CONFIG_SECTION_TRUNCATED 1u
#define OMNI_CONFIG_SECTION_FRAMES 2u
#define OMNI_CONFIG_SECTION_COLUMNS 4u
#define OMNI_CONFIG_SECTION_DETAILS 8u
#define OMNI_CONFIG_SECTION_DETAILS_TRUNCATED 16u
#define OMNI_CONFIG_FRAME_PRESENT 1u

#define OMNI_CONFIG_WINDOW_FLOATING 1u
#define OMNI_CONFIG_WINDOW_FULLSCREEN 2u
#define OMNI_CONFIG_WINDOW_MINIMIZED 4u
#define OMNI_CONFIG_WINDOW_NATIVE_FULLSCREEN 8u
#define OMNI_CONFIG_WINDOW_TOPMOST 16u

#define OMNI_CONFIG_DETAIL_VISIBLE 1u
#define OMNI_CONFIG_DETAIL_APP_HIDDEN 2u
#define OMNI_CONFIG_DETAIL_NATIVE_FULLSCREEN 4u
#define OMNI_CONFIG_DETAIL_FORCE_TILE 8u
#define OMNI_CONFIG_DETAIL_FORCE_FLOAT 16u
#define OMNI_CONFIG_DETAIL_HIDDEN_SHIFT 5u
#define OMNI_CONFIG_DETAIL_WORKSPACE_INACTIVE 1u
#define OMNI_CONFIG_DETAIL_TAB_INACTIVE 2u
#define OMNI_CONFIG_DETAIL_LAYOUT_TRANSIENT 3u
#define OMNI_CONFIG_DETAIL_SCRATCHPAD 4u

#define OMNI_CONFIG_WORKSPACE_DETAIL_FOCUSED 1u
#define OMNI_CONFIG_WORKSPACE_DETAIL_VISIBLE 2u
#define OMNI_CONFIG_WORKSPACE_DETAIL_CURRENT 4u
#define OMNI_CONFIG_WORKSPACE_DETAIL_DWINDLE 8u
#define OMNI_CONFIG_WORKSPACE_DETAIL_COLUMNS 16u
#define OMNI_CONFIG_COLUMN_TABBED 1u
#define OMNI_CONFIG_COLUMN_VIEWPORT_SHIFT 1u
#define OMNI_CONFIG_COLUMN_VIEWPORT_BEFORE 0u
#define OMNI_CONFIG_COLUMN_VIEWPORT_INTERSECTING 1u
#define OMNI_CONFIG_COLUMN_VIEWPORT_AFTER 2u

#define OMNI_CONFIG_MONITOR_DETAIL_MAIN 1u
#define OMNI_CONFIG_MONITOR_DETAIL_CURRENT 2u
#define OMNI_CONFIG_MONITOR_DETAIL_HAS_NOTCH 4u
#define OMNI_CONFIG_MONITOR_DETAIL_NOTCH 8u
#define OMNI_CONFIG_MONITOR_DETAIL_VERTICAL 16u
#define OMNI_CONFIG_MONITOR_DETAIL_FULLSCREEN_OUTER_GAPS 32u
#define OMNI_CONFIG_MONITOR_BAR_FRAME_LIMIT 2u

#define OMNI_CONFIG_PLACEMENT_COLUMN 1u
#define OMNI_CONFIG_PLACEMENT_VERTICAL 2u

#define OMNI_CONFIG_FOCUS_TARGET_NATIVE_FULLSCREEN 1u

#define OMNI_CONFIG_SECTION_DWINDLE 64u
#define OMNI_CONFIG_SECTION_MARKS 65u
#define OMNI_CONFIG_SECTION_APPS 66u
#define OMNI_CONFIG_SECTION_RULES 67u
#define OMNI_CONFIG_SECTION_WORKSPACE_BAR 68u
#define OMNI_CONFIG_BAR_ROW_HEADER 1u
#define OMNI_CONFIG_BAR_ROW_DISPLAY 2u
#define OMNI_CONFIG_BAR_ROW_SCRATCHPAD 3u
#define OMNI_CONFIG_BAR_ROW_WORKSPACE 4u
#define OMNI_CONFIG_BAR_ROW_PILL 5u
#define OMNI_CONFIG_BAR_ENABLED 1u
#define OMNI_CONFIG_BAR_VISIBLE 2u
#define OMNI_CONFIG_BAR_LABELS 4u
#define OMNI_CONFIG_BAR_FOCUSED 8u
#define OMNI_CONFIG_SECTION_SHELL 69u
#define OMNI_CONFIG_SHELL_STATE_LOADING 0u
#define OMNI_CONFIG_SHELL_STATE_LOADED 1u
#define OMNI_CONFIG_SHELL_STATE_FAILED 2u
#define OMNI_CONFIG_SHELL_STATE_FALLBACK 3u
#define OMNI_CONFIG_SECTION_INACTIVE_DIMMING 70u
#define OMNI_CONFIG_DIMMING_ENABLED 1u
#define OMNI_CONFIG_DIMMING_LIGHT 2u
#define OMNI_CONFIG_RULE_ASSIGN_ALL_PRESENT 1u
#define OMNI_CONFIG_RULE_ASSIGN_ALL 2u
#define OMNI_CONFIG_RULE_INITIAL_SPAN 4u
#define OMNI_CONFIG_RULE_MIN_WIDTH 8u
#define OMNI_CONFIG_RULE_MIN_HEIGHT 16u
#define OMNI_CONFIG_RULE_SCRATCHPAD 32u
#define OMNI_CONFIG_RULE_VALID 64u
#define OMNI_CONFIG_RULE_PASS_THROUGH 128u
#define OMNI_CONFIG_RULE_EXEMPT_PRESENT 1u
#define OMNI_CONFIG_RULE_EXEMPT 2u
#define OMNI_CONFIG_DWINDLE_SPLIT 0u
#define OMNI_CONFIG_DWINDLE_LEAF 1u
#define OMNI_CONFIG_DWINDLE_HORIZONTAL 0u
#define OMNI_CONFIG_DWINDLE_VERTICAL 1u
#define OMNI_CONFIG_DWINDLE_LEFT 1u
#define OMNI_CONFIG_DWINDLE_RIGHT 2u
#define OMNI_CONFIG_DWINDLE_UP 3u
#define OMNI_CONFIG_DWINDLE_DOWN 4u
#define OMNI_CONFIG_DWINDLE_MEMBER_LIMIT 256u

#define OMNI_CONFIG_STORE_STRING_LIMIT 4096u
#define OMNI_CONFIG_STORE_KEY_LENGTH 64u
#define OMNI_CONFIG_STORE_LIST_LIMIT 64u
#define OMNI_CONFIG_STORE_DEPTH_LIMIT 8u
#define OMNI_CONFIG_STORE_BYTE_LIMIT 65536u
#define OMNI_CONFIG_STORE_WIRE_LIMIT 327680u
#define OMNI_CONFIG_STORE_WRITE_LIMIT 64u

#define OMNI_CONFIG_STORE_FALSE 1u
#define OMNI_CONFIG_STORE_TRUE 2u
#define OMNI_CONFIG_STORE_NUMBER 3u
#define OMNI_CONFIG_STORE_STRING 4u
#define OMNI_CONFIG_STORE_LIST 5u
#define OMNI_CONFIG_STORE_TABLE 6u

typedef struct omni_config_vm omni_config_vm;

typedef struct omni_config_timer {
    uint32_t callback_id;
    bool repeats;
    double seconds;
    uint32_t reads;
    double first_seconds;
} omni_config_timer;

typedef struct omni_config_rect {
    double x, y, width, height;
    bool present;
} omni_config_rect;

typedef enum omni_config_edge_kind {
    OMNI_EDGE_WORKSPACE, OMNI_EDGE_MONITOR, OMNI_EDGE_GEOMETRY, OMNI_WINDOW_TITLE,
    OMNI_WINDOW_MINIMIZED, OMNI_WINDOW_FULLSCREEN, OMNI_WINDOW_FLOATING,
    OMNI_EDGE_MISSED, OMNI_EDGE_APPEARANCE
} omni_config_edge_kind;

typedef struct omni_config_edge {
    omni_config_edge_kind kind;
    bool flag;
    uint64_t missed;
    omni_config_span id, name, previous_id, previous_name;
    omni_config_rect frame, previous_frame, visible_frame, previous_visible_frame;
} omni_config_edge;

typedef struct omni_config_trigger {
    omni_config_span id;
    omni_config_span bundle_id;
    omni_config_span name;
    omni_config_span layout;
    const omni_config_edge *edge;
    omni_config_span snapshot;
} omni_config_trigger;

typedef struct omni_config_launch_result {
    omni_config_span status, standard_output, standard_error, error;
    int32_t code, signal;
    bool has_code, has_signal, stdout_truncated, stderr_truncated;
} omni_config_launch_result;

typedef struct omni_config_location {
    uint32_t source_id;
    int line;
} omni_config_location;

typedef struct omni_config_module {
    uint32_t id;
    omni_config_span name;
    omni_config_span source;
} omni_config_module;

typedef bool (*omni_read_module)(void *context, uint32_t requester, omni_config_span spec,
    omni_config_module *module, char *error, size_t capacity);

omni_status omni_metadata_parse(omni_config_span source, void *context, omni_settings_table table,
    uint32_t *line, char *error, size_t capacity) OMNI_NOEXCEPT;
omni_status omni_metadata_compile_luau(omni_config_span source, int *line, char *error, size_t capacity) OMNI_NOEXCEPT;

omni_status omni_settings_evaluate(const char *filename, omni_config_span source, size_t heap_limit, uint64_t budget, bool shellNumbers,
    void *context, omni_settings_field field, omni_settings_formula formula, omni_settings_constructor constructor,
    omni_settings_comment comment, omni_settings_return_site return_site,
    omni_settings_table table, omni_read_module read_module, omni_config_location *site, char *error, size_t capacity) OMNI_NOEXCEPT;

#define OMNI_NATIVE_BUDGET_INTERVAL 4096u

void omni_native_budget_expire_next_check(void) OMNI_NOEXCEPT;
bool omni_native_budget_cancel_expiry(void) OMNI_NOEXCEPT;

typedef enum omni_config_value_kind {
    OMNI_CONFIG_STRING,
    OMNI_CONFIG_NUMBER,
    OMNI_CONFIG_BOOLEAN
} omni_config_value_kind;

typedef struct omni_config_field {
    omni_config_span name;
    omni_config_value_kind kind;
    omni_config_span string_value;
    double number_value;
    bool bool_value;
} omni_config_field;

typedef struct omni_config_workspace_request {
    omni_config_span action;
    omni_config_field target;
    omni_config_field argument;
    bool has_argument;
    const omni_config_field *options;
    size_t option_count;
} omni_config_workspace_request;

typedef enum omni_config_effect_kind {
    OMNI_CONFIG_OPEN_APP,
    OMNI_CONFIG_RUN_PROGRAM,
    OMNI_CONFIG_SHOW_NOTICE
} omni_config_effect_kind;

typedef struct omni_config_dwindle_node {
    uint8_t kind;
    uint8_t orientation;
    double ratio;
    uint16_t first_member;
    uint16_t member_count;
    uint16_t active;
} omni_config_dwindle_node;

typedef struct omni_config_dwindle_tree {
    omni_config_span workspace_id;
    omni_config_span revision;
    uint8_t preselect;
    const omni_config_dwindle_node *nodes;
    size_t node_count;
    const omni_config_span *members;
    size_t member_count;
} omni_config_dwindle_tree;

typedef enum omni_config_batch_action {
    OMNI_CONFIG_BATCH_MOVE_TO_WORKSPACE,
    OMNI_CONFIG_BATCH_PLACE_IN_OWN_COLUMN
} omni_config_batch_action;

typedef struct omni_config_batch_row {
    omni_config_batch_action action;
    omni_config_span window_id;
    omni_config_span from_workspace_id;
    omni_config_span workspace_id;
    uint64_t slot;
} omni_config_batch_row;

typedef struct omni_config_store_read {
    char *bytes;
    size_t capacity;
    size_t size;
} omni_config_store_read;

typedef struct omni_config_store_callbacks {
    bool (*get)(void *context, omni_config_span key, omni_config_store_read *read, char *error, size_t capacity);
    bool (*set)(void *context, omni_config_span key, omni_config_span value,
        omni_config_location location, char *error, size_t capacity);
    bool (*clear)(void *context, const omni_config_span *key, omni_config_location location, char *error,
        size_t capacity);
} omni_config_store_callbacks;

typedef bool (*omni_config_rule_apply_callback)(void *context, const omni_config_field *target,
    omni_config_location location, char *error, size_t capacity);

typedef bool (*omni_config_shell_control_callback)(void *context, const omni_config_span *words, size_t count,
    omni_config_location location, char *error, size_t capacity);

typedef struct omni_config_binding_options {
    omni_config_span mode_key;
    omni_config_span mode;
    omni_config_span label;
    uint32_t reads;
    bool repeat_while_held;
    bool on_release;
} omni_config_binding_options;

typedef struct omni_config_filter_values {
    const omni_config_span *words;
    size_t count;
} omni_config_filter_values;

typedef struct omni_config_event_filter {
    omni_config_filter_values bundle_id, workspace, monitor;
} omni_config_event_filter;

typedef struct omni_config_named_function_options {
    uint32_t reads;
    bool from_widgets;
    const omni_config_event_filter *filter;
} omni_config_named_function_options;

typedef bool (*omni_config_launch_capture_callback)(void *context, const omni_config_span *words, size_t count,
    uint32_t callback_id, uint32_t reads, omni_config_location location, char *error, size_t capacity);

typedef bool (*omni_config_batch_callback)(void *context, const omni_config_batch_row *rows, size_t count,
    omni_config_location location, char *error, size_t capacity);

typedef enum omni_config_niri_placement_kind {
    OMNI_CONFIG_NIRI_PLACEMENT_DEFAULT = 0,
    OMNI_CONFIG_NIRI_PLACEMENT_OWN_COLUMN,
    OMNI_CONFIG_NIRI_PLACEMENT_FOCUSED_TAB
} omni_config_niri_placement_kind;

typedef struct omni_config_niri_placement {
    omni_config_niri_placement_kind kind;
    bool tabbed;
} omni_config_niri_placement;

typedef struct omni_config_placement_policy {
    omni_config_span match_bundle_id;
    omni_config_span match_workspace;
    omni_config_span match_display;
    omni_config_span workspace;
    bool has_niri;
    omni_config_niri_placement otherwise;
    int32_t at_column_count;
    omni_config_niri_placement at_count_action;
} omni_config_placement_policy;

typedef struct omni_config_focus_policy {
    omni_config_span bundle_id;
    bool has_keep;
    bool keep;
} omni_config_focus_policy;

typedef bool (*omni_config_focus_callback)(void *context, const omni_config_focus_policy *policy);

typedef bool (*omni_config_placement_callback)(void *context, const omni_config_placement_policy *policy);

typedef struct omni_config_callbacks {
    bool (*resolve)(void *context, uint16_t group, const omni_config_word *words, size_t count,
        omni_config_location location, uint32_t *action_id, char *error, size_t capacity);
    bool (*bind)(void *context, omni_config_span chord, uint32_t action_id, omni_config_binding_options options,
        omni_config_location location, char *error, size_t capacity);
    omni_read_module read_module;
    bool (*rule)(void *context, const omni_config_field *fields, size_t count,
        const omni_config_span *pass_through, size_t pass_through_count,
        omni_config_location location, char *error, size_t capacity);
    bool (*bind_function)(void *context, omni_config_span chord, uint32_t callback_id, omni_config_binding_options options,
        omni_config_location location, char *error, size_t capacity);
    bool (*dispatch)(void *context, uint32_t action_id, omni_config_location location, char *error, size_t capacity);
    void (*log)(void *context, omni_config_span message, omni_config_location location);
    bool (*named_function)(void *context, bool is_event, omni_config_span name, uint32_t callback_id,
        omni_config_named_function_options options, omni_config_location location, char *error, size_t capacity);
    bool (*effect)(void *context, omni_config_effect_kind kind, const omni_config_span *words, size_t count,
        omni_config_location location, uint32_t *action_id, char *error, size_t capacity);
    bool (*window)(void *context, const omni_config_span *words, size_t count, uint64_t selector,
        const omni_config_field *destination, size_t destination_count, omni_config_location location,
        char *error, size_t capacity);
    bool (*mark)(void *context, omni_config_span action, omni_config_span name,
        omni_config_location location, char *error, size_t capacity);
    bool (*workspace)(void *context, const omni_config_workspace_request *request, omni_config_location location,
        char *error, size_t capacity);
    omni_config_rule_apply_callback rule_apply;
    omni_config_shell_control_callback shell_control;
    bool (*dwindle)(void *context, const omni_config_dwindle_tree *tree, omni_config_location location, char *error,
        size_t capacity);
    bool (*mode)(void *context, omni_config_span name, bool one_shot, omni_config_location location,
        uint32_t *action_id, char *error, size_t capacity);
    omni_config_store_callbacks store;
    omni_config_launch_capture_callback launch_capture;
    omni_config_batch_callback batch;
    omni_config_placement_callback placement;
    omni_config_focus_callback focus;
} omni_config_callbacks;

typedef struct omni_config_stats {
    size_t peak_bytes;
    omni_config_location location;
    uint32_t module_executions;
    uint32_t cancelled_timers;
    uint32_t created_timers;
    uint32_t rearmed_timers;
    uint64_t allocations;
    bool store_used;
    bool launches_staged;
} omni_config_stats;

omni_status omni_config_evaluate(const char *chunk_name, omni_config_span source,
    size_t heap_limit, uint64_t cpu_budget_ns, const omni_config_callbacks *callbacks,
    void *context, omni_config_stats *stats, char *error, size_t error_capacity) OMNI_NOEXCEPT;
omni_status omni_config_load(const char *chunk_name, omni_config_span source,
    size_t heap_limit, uint64_t cpu_budget_ns, const omni_config_callbacks *callbacks,
    void *context, omni_config_stats *stats, char *error, size_t error_capacity, omni_config_vm **resident) OMNI_NOEXCEPT;
omni_status omni_config_invoke(omni_config_vm *resident, uint32_t callback_id, omni_config_trigger trigger,
    uint64_t cpu_budget_ns, void *context, omni_config_stats *stats, char *error, size_t error_capacity) OMNI_NOEXCEPT;
omni_status omni_config_invoke_launch_result(omni_config_vm *resident, uint32_t callback_id, omni_config_trigger trigger,
    const omni_config_launch_result *result, uint64_t cpu_budget_ns, void *context, omni_config_stats *stats,
    char *error, size_t error_capacity) OMNI_NOEXCEPT;
bool omni_config_has_launches(const omni_config_vm *resident) OMNI_NOEXCEPT;
void omni_config_finish_launches(omni_config_vm *resident, bool commit) OMNI_NOEXCEPT;
void omni_config_release_launch(omni_config_vm *resident, uint32_t callback_id) OMNI_NOEXCEPT;
void omni_config_clear_launches(omni_config_vm *resident) OMNI_NOEXCEPT;
void omni_config_destroy(omni_config_vm *resident) OMNI_NOEXCEPT;
const omni_config_timer *omni_config_timer_at(const omni_config_vm *resident, uint32_t slot) OMNI_NOEXCEPT;
double omni_config_timer_rearm(const omni_config_vm *resident, uint32_t slot) OMNI_NOEXCEPT;
void omni_config_finish_timers(omni_config_vm *resident, uint32_t mask, bool commit) OMNI_NOEXCEPT;
void omni_config_release_timer(omni_config_vm *resident, uint32_t callback_id) OMNI_NOEXCEPT;
uint64_t omni_config_live_vm_count(void) OMNI_NOEXCEPT;
uint64_t omni_config_vm_entry_count(void) OMNI_NOEXCEPT;

omni_vm *omni_vm_create(size_t memory_limit_bytes, const char *data_keys, size_t data_keys_length) OMNI_NOEXCEPT;
omni_status omni_vm_destroy(omni_vm *vm) OMNI_NOEXCEPT;
omni_status omni_vm_load(omni_vm *vm, const char *chunk_name, const char *source, size_t source_length, uint64_t budget_ns, char *error, size_t error_capacity) OMNI_NOEXCEPT;
void omni_vm_collect(omni_vm *vm) OMNI_NOEXCEPT;
void omni_vm_set_formatter(omni_vm *vm, omni_formatter formatter, void *context) OMNI_NOEXCEPT;
void omni_vm_set_measurer(omni_vm *vm, omni_measurer measurer, void *context) OMNI_NOEXCEPT;
typedef struct omni_font_family {
    const char *name;
    size_t length;
    uint8_t id;
} omni_font_family;

omni_status omni_vm_set_fonts(omni_vm *vm, const omni_font_family *families, size_t count) OMNI_NOEXCEPT;
omni_status omni_vm_global_number(omni_vm *vm, const char *name, double *out) OMNI_NOEXCEPT;
omni_status omni_vm_global_boolean(omni_vm *vm, const char *name, bool *out) OMNI_NOEXCEPT;
omni_status omni_vm_global_function(omni_vm *vm, const char *name) OMNI_NOEXCEPT;
omni_status omni_vm_add_module(omni_vm *vm, const char *path, size_t path_length, const char *source, size_t source_length) OMNI_NOEXCEPT;
omni_status omni_vm_set_module_limit(omni_vm *vm, size_t limit) OMNI_NOEXCEPT;
bool omni_vm_module_matches(const omni_vm *vm, const char *path, size_t path_length, const char *source, size_t source_length) OMNI_NOEXCEPT;
typedef struct omni_module_change {
    const char *path;
    size_t path_length;
    const char *source;
    size_t source_length;
    bool remove;
} omni_module_change;

omni_status omni_vm_reload_components(omni_vm *vm, const uint8_t *widget_names, size_t names_length,
    const omni_module_change *changes, size_t change_count, uint64_t budget_ns, char *error, size_t error_capacity) OMNI_NOEXCEPT;
omni_status omni_vm_configure_components(omni_vm *vm, const uint8_t *value, size_t length, uint64_t budget_ns, char *error, size_t error_capacity) OMNI_NOEXCEPT;
typedef struct omni_capture_stats {
    uint64_t capture_id;
    uint64_t vm_bytes_begin;
    uint64_t vm_bytes;
    uint64_t tree_encodes;
    uint64_t input_handlers;
    uint64_t trigger_handlers;
    uint64_t service_handlers;
    uint64_t provider_handlers;
    uint64_t drop_handlers;
    uint64_t drag_handlers;
    uint64_t json_decodes;
    uint64_t json_decode_successes;
    uint64_t provider_topic_inputs;
    uint64_t provider_topic_decodes;
    uint64_t provider_topic_decode_successes;
    uint64_t provider_event_decodes;
    uint64_t provider_event_decode_successes;
    uint64_t provider_result_decodes;
    uint64_t provider_result_decode_successes;
    uint64_t reservations;
    uint64_t reservation_peak;
    uint64_t owner_reservation_peak;
    uint64_t http_reservations;
    uint64_t http_reservation_peak;
    uint64_t owner_rejections;
    uint64_t package_rejections;
    uint64_t http_rejections;
    uint64_t backlog_rejections;
    uint64_t id_rejections;
    uint64_t bytecode_compiles;
} omni_capture_stats;

bool omni_vm_capture_begin(omni_vm *vm, uint64_t capture_id, omni_capture_stats *out) OMNI_NOEXCEPT;
bool omni_vm_capture_snapshot(const omni_vm *vm, uint64_t capture_id, omni_capture_stats *out) OMNI_NOEXCEPT;
bool omni_vm_capture_end(omni_vm *vm, uint64_t capture_id, omni_capture_stats *out) OMNI_NOEXCEPT;

size_t omni_vm_bytes_in_use(const omni_vm *vm) OMNI_NOEXCEPT;
size_t omni_vm_problem_count(omni_vm *vm) OMNI_NOEXCEPT;
uint64_t omni_vm_problem_revision(const omni_vm *vm) OMNI_NOEXCEPT;
void omni_vm_recheck_problems(omni_vm *vm) OMNI_NOEXCEPT;
const char *omni_vm_problem(const omni_vm *vm, size_t index, size_t *length) OMNI_NOEXCEPT;
const char *omni_element_type(size_t element) OMNI_NOEXCEPT;
const char *omni_element_property(size_t element, size_t index) OMNI_NOEXCEPT;
uint32_t omni_vm_string_count(const omni_vm *vm) OMNI_NOEXCEPT;
size_t omni_vm_string_bytes(const omni_vm *vm) OMNI_NOEXCEPT;
void omni_vm_reset_strings(omni_vm *vm) OMNI_NOEXCEPT;

omni_instance *omni_instance_create(omni_vm *vm) OMNI_NOEXCEPT;
void omni_instance_destroy(omni_instance *instance) OMNI_NOEXCEPT;
omni_status omni_instance_set_window_offer(omni_instance *instance, const char *view_name, size_t view_name_length, double width, double height) OMNI_NOEXCEPT;
omni_status omni_instance_set_number(omni_instance *instance, const char *key, double value) OMNI_NOEXCEPT;
omni_status omni_instance_set_string(omni_instance *instance, const char *key, const char *value, size_t length) OMNI_NOEXCEPT;
omni_status omni_instance_set_value(omni_instance *instance, const char *key, const uint8_t *value, size_t length) OMNI_NOEXCEPT;
bool omni_instance_needs_render(omni_instance *instance, omni_view view, uint64_t changed) OMNI_NOEXCEPT;
omni_status omni_instance_render(omni_instance *instance, omni_view view, uint64_t budget_ns, omni_render_stats *stats, char *error, size_t error_capacity) OMNI_NOEXCEPT;
omni_status omni_instance_invoke(omni_instance *instance, omni_view view, uint32_t action, uint64_t source, const uint8_t *event, size_t event_length, uint64_t budget_ns, char *error, size_t error_capacity, bool clicked) OMNI_NOEXCEPT;
typedef enum omni_flex_command_staging_result {
    OMNI_FLEX_COMMAND_STAGED,
    OMNI_FLEX_COMMAND_DUPLICATE,
    OMNI_FLEX_COMMAND_FULL
} omni_flex_command_staging_result;
typedef struct omni_flex_command_sink {
    void *context;
    omni_flex_command_staging_result (*stage)(void *context, const uint8_t *name, size_t size);
} omni_flex_command_sink;
omni_status omni_instance_invoke_click(omni_instance *instance, omni_view view, uint32_t action, uint64_t source,
    const uint8_t *event, size_t event_length, uint64_t budget_ns, char *error, size_t error_capacity,
    const omni_flex_command_sink *sink, bool clicked) OMNI_NOEXCEPT;
omni_status omni_instance_trigger(omni_instance *instance, const uint8_t *event, size_t event_length, uint64_t budget_ns, char *error, size_t error_capacity) OMNI_NOEXCEPT;
const uint8_t *omni_instance_output(const omni_instance *instance, omni_view view, size_t *size) OMNI_NOEXCEPT;
void omni_instance_discard_output(omni_instance *instance, omni_view view) OMNI_NOEXCEPT;
size_t omni_instance_message_count(const omni_instance *instance, omni_message_kind kind) OMNI_NOEXCEPT;
const char *omni_instance_message(const omni_instance *instance, omni_message_kind kind, size_t index, size_t *length) OMNI_NOEXCEPT;
void omni_instance_clear_messages(omni_instance *instance) OMNI_NOEXCEPT;

typedef struct omni_owner_token {
    uint64_t generation;
    uint32_t owner;
    uint32_t epoch;
} omni_owner_token;

bool omni_instance_action_owner(omni_instance *instance, omni_view view, uint32_t action, omni_owner_token *owner) OMNI_NOEXCEPT;

typedef enum omni_render_step_kind {
    OMNI_RENDER_IDLE = 0,
    OMNI_RENDER_ROOT = 1,
    OMNI_RENDER_COMPONENT_VIEW = 2,
    OMNI_RENDER_ACTIVITY = 3,
    OMNI_RENDER_ASSEMBLE = 4
} omni_render_step_kind;

typedef struct omni_render_step_stats {
    omni_render_step_kind kind;
    omni_status unit_status;
    omni_owner_token owner;
    uint64_t unit_id;
    uint32_t unit_epoch;
    uint64_t background_deps;
    bool done;
    omni_render_stats render;
} omni_render_step_stats;

omni_status omni_instance_begin_update(omni_instance *instance, omni_view view, uint64_t changed, bool visible) OMNI_NOEXCEPT;
omni_status omni_instance_step_update(omni_instance *instance, omni_view view, uint64_t budget_ns, omni_render_step_stats *stats, char *error, size_t error_capacity) OMNI_NOEXCEPT;
void omni_instance_cancel_update(omni_instance *instance, omni_view view) OMNI_NOEXCEPT;
uint64_t omni_instance_background_dependencies(const omni_instance *instance) OMNI_NOEXCEPT;

typedef enum omni_service_kind {
    OMNI_SERVICE_TIMER = 0,
    OMNI_SERVICE_STORE = 1,
    OMNI_SERVICE_CONFIG = 2,
    OMNI_SERVICE_HTTP = 3,
    OMNI_SERVICE_PROVIDER = 4,
    OMNI_SERVICE_DROP = 5,
    OMNI_SERVICE_DESKTOP = 6,
    OMNI_SERVICE_RESOURCE = 7,
    OMNI_SERVICE_DRAG = 8,
    OMNI_SERVICE_WINDOW = 9
} omni_service_kind;

typedef struct omni_resource_id {
    uint8_t bytes[16];
} omni_resource_id;

typedef struct omni_resource_descriptor {
    const char *name;
    size_t name_length;
    const char *kind;
    size_t kind_length;
    const char *uti;
    size_t uti_length;
} omni_resource_descriptor;

typedef struct omni_resource_token_descriptor {
    omni_resource_id token;
    omni_resource_descriptor descriptor;
} omni_resource_token_descriptor;

omni_status omni_vm_seed_resource_tokens(omni_vm *vm, const char *owner_name, size_t owner_name_length, const omni_resource_token_descriptor *tokens, size_t count, const char *load_error, size_t load_error_length, char *error, size_t error_capacity) OMNI_NOEXCEPT;
omni_status omni_vm_complete_resource(omni_vm *vm, omni_owner_token owner, uint64_t id, bool ok, uint64_t resource_revision, uint64_t size, bool has_size, const char *operation_error, size_t operation_error_length, uint64_t budget_ns, bool *handled, char *error, size_t error_capacity) OMNI_NOEXCEPT;

typedef enum omni_resource_state {
    OMNI_RESOURCE_PENDING = 0,
    OMNI_RESOURCE_READY = 1,
    OMNI_RESOURCE_FAILED = 2
} omni_resource_state;

typedef struct omni_resource_update {
    omni_resource_id id;
    uint64_t revision;
    omni_resource_state state;
    uint64_t size;
    bool has_size;
    const char *error;
    size_t error_length;
} omni_resource_update;

omni_status omni_vm_admit_resources(omni_vm *vm, omni_owner_token owner, const omni_resource_descriptor *descriptors, size_t count, omni_resource_id *ids, char *error, size_t error_capacity) OMNI_NOEXCEPT;
bool omni_vm_release_resources(omni_vm *vm, omni_owner_token owner, const omni_resource_id *ids, size_t count) OMNI_NOEXCEPT;
omni_status omni_vm_update_resources(omni_vm *vm, omni_owner_token owner, const omni_resource_update *updates, size_t count, bool *applied, char *error, size_t error_capacity) OMNI_NOEXCEPT;
size_t omni_vm_resource_count(const omni_vm *vm, omni_owner_token owner) OMNI_NOEXCEPT;
omni_status omni_instance_reserve_drop(omni_instance *instance, omni_view view, uint32_t action, uint64_t source, omni_owner_token *owner, uint64_t *id, char *error, size_t error_capacity) OMNI_NOEXCEPT;
omni_status omni_vm_deliver_drop(omni_vm *vm, omni_owner_token owner, uint64_t id, const omni_resource_id *resources, size_t count, double x, double y, uint64_t budget_ns, bool *handled, char *error, size_t error_capacity) OMNI_NOEXCEPT;
bool omni_vm_finish_drop(omni_vm *vm, omni_owner_token owner, uint64_t id) OMNI_NOEXCEPT;
omni_status omni_instance_reserve_drag(omni_instance *instance, omni_view view, uint32_t declaration, uint32_t action, uint64_t source, omni_owner_token *owner, uint64_t *id, omni_resource_id *resources, size_t capacity, size_t *count, char *error, size_t error_capacity) OMNI_NOEXCEPT;
omni_status omni_vm_begin_drag(omni_vm *vm, omni_owner_token owner, uint64_t id, uint64_t budget_ns, bool *handled, char *error, size_t error_capacity) OMNI_NOEXCEPT;
omni_status omni_vm_finish_drag(omni_vm *vm, omni_owner_token owner, uint64_t id, bool copied, bool deliver, uint64_t budget_ns, bool *handled, char *error, size_t error_capacity) OMNI_NOEXCEPT;
omni_status omni_instance_resolve_anchor(omni_instance *instance, omni_view view, omni_owner_token owner, omni_desktop_anchor anchor, omni_anchor_step *steps, size_t capacity, size_t *count, char *error, size_t error_capacity) OMNI_NOEXCEPT;
omni_status omni_vm_complete_desktop(omni_vm *vm, omni_owner_token owner, uint64_t id, const uint8_t *value, size_t value_length, const omni_resource_id *resources, size_t count, uint64_t budget_ns, bool *handled, bool *resources_transferred, char *error, size_t error_capacity) OMNI_NOEXCEPT;

typedef struct omni_service_request {
    omni_service_kind kind;
    omni_owner_token owner;
    uint64_t id;
    uint64_t revision;
    double seconds;
    bool cancelled;
    bool clicked;
    const char *owner_name;
    size_t owner_name_length;
    const uint8_t *value;
    size_t value_length;
    uint32_t display;
    omni_view view;
    uint64_t surface;
} omni_service_request;

typedef struct omni_service_stats {
    uint32_t reserved;
    uint32_t pending;
    uint32_t cancellations;
} omni_service_stats;

omni_status omni_vm_set_service_generation(omni_vm *vm, uint64_t generation) OMNI_NOEXCEPT;
omni_status omni_vm_set_configuration_enabled(omni_vm *vm, bool enabled) OMNI_NOEXCEPT;
omni_status omni_vm_seed_store(omni_vm *vm, const char *owner_name, size_t owner_name_length, const uint8_t *value, size_t value_length, const char *store_error, size_t store_error_length, char *error, size_t error_capacity) OMNI_NOEXCEPT;
bool omni_vm_next_service(omni_vm *vm, omni_service_request *out) OMNI_NOEXCEPT;
omni_status omni_vm_progress_service(omni_vm *vm, omni_owner_token owner, uint64_t id, const uint8_t *value, size_t value_length, uint64_t budget_ns, bool *handled, char *error, size_t error_capacity) OMNI_NOEXCEPT;
omni_status omni_vm_complete_service(omni_vm *vm, omni_owner_token owner, uint64_t id, uint64_t revision, const uint8_t *value, size_t value_length, uint64_t budget_ns, bool *handled, char *error, size_t error_capacity) OMNI_NOEXCEPT;
omni_status omni_vm_close_services(omni_vm *vm) OMNI_NOEXCEPT;
omni_service_stats omni_vm_service_stats(const omni_vm *vm) OMNI_NOEXCEPT;
size_t omni_vm_message_count(const omni_vm *vm, omni_message_kind kind) OMNI_NOEXCEPT;
const char *omni_vm_message(const omni_vm *vm, omni_message_kind kind, size_t index, size_t *length) OMNI_NOEXCEPT;
void omni_vm_clear_messages(omni_vm *vm) OMNI_NOEXCEPT;
bool omni_vm_message_origin(const omni_vm *vm, omni_message_kind kind, size_t index, omni_owner_token *owner,
    uint32_t *display_id, omni_view *view, uint64_t *surface) OMNI_NOEXCEPT;
uint32_t omni_instance_display_id(const omni_instance *instance) OMNI_NOEXCEPT;
#define OMNI_NO_DISPLAY UINT32_MAX

bool omni_vm_cancel_service(omni_vm *vm, omni_owner_token owner, uint64_t id) OMNI_NOEXCEPT;

typedef enum omni_provider_status {
    OMNI_PROVIDER_UNCHANGED = 0,
    OMNI_PROVIDER_STARTING = 1,
    OMNI_PROVIDER_RUNNING = 2,
    OMNI_PROVIDER_STOPPED = 3,
    OMNI_PROVIDER_EXITED = 4,
    OMNI_PROVIDER_FAILED = 5,
    OMNI_PROVIDER_NOT_APPROVED = 6
} omni_provider_status;

typedef struct omni_provider_topic {
    const char *name;
    size_t name_length;
    const char *json;
    size_t json_length;
    bool removed;
} omni_provider_topic;

typedef struct omni_provider_snapshot {
    uint64_t incarnation;
    omni_provider_status status;
    const char *error;
    size_t error_length;
    int32_t exit_code;
    const omni_provider_topic *topics;
    size_t topic_count;
} omni_provider_snapshot;

omni_status omni_vm_complete_provider(omni_vm *vm, omni_owner_token owner, uint64_t id, bool ok,
    const char *json, size_t json_length, const omni_resource_id *resources, size_t resource_count,
    uint64_t budget_ns, bool *handled, bool *resources_transferred, char *error, size_t error_capacity) OMNI_NOEXCEPT;

bool omni_vm_component_owner(omni_vm *vm, const char *id, size_t id_length, omni_owner_token *owner) OMNI_NOEXCEPT;
omni_status omni_vm_provider_update(omni_vm *vm, omni_owner_token owner, const omni_provider_snapshot *snapshot,
    uint64_t budget_ns, bool *applied, char *error, size_t error_capacity) OMNI_NOEXCEPT;
omni_status omni_vm_provider_receive(omni_vm *vm, omni_owner_token owner, uint64_t incarnation,
    const char *name, size_t name_length, const char *json, size_t json_length,
    uint64_t budget_ns, bool *handled, char *error, size_t error_capacity) OMNI_NOEXCEPT;

#ifdef __cplusplus
}
#endif

#endif
