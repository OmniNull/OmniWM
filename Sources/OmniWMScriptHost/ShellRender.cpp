// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

#include "ScriptHostInternal.h"
#include "ScriptUTF8.h"

#include <algorithm>
#include <array>
#include <cctype>
#include <charconv>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include <memory>
#include <map>
#include <string>
#include <string_view>
#include <time.h>
#include <utility>
#include <unordered_set>

using namespace omni_detail;

namespace {

enum Atom : int16_t {
    AtomKind,
    AtomKey,
    AtomAxis,
    AtomWidth,
    AtomHeight,
    AtomGrow,
    AtomGap,
    AtomPadding,
    AtomCenter,
    AtomStretch,
    AtomFill,
    AtomBorder,
    AtomBorderWidth,
    AtomRadius,
    AtomOpacity,
    AtomText,
    AtomReserve,
    AtomStyle,
    AtomColor,
    AtomName,
    AtomValue,
    AtomOnClick,
    AtomHover,
    AtomAnimate,
    AtomApp,
    AtomPopout,
    AtomSource,
    AtomValues,
    AtomFps,
    AtomAlign,
    AtomTarget,
    AtomMenu,
    AtomPreview,
    AtomDrag,
    AtomDrop,
    AtomDx,
    AtomDy,
    AtomScale,
    AtomShadow,
    AtomShadowRadius,
    AtomOnRightClick,
    AtomOnScroll,
    AtomSize,
    AtomWeight,
    AtomMaxWidth,
    AtomWindow,
    AtomPid,
    AtomPlaceholder,
    AtomHoverScale,
    AtomHoverOpacity,
    AtomHelp,
    AtomImage,
    AtomOnChange,
    AtomScroll,
    AtomMaterial,
    AtomHoverAnimate,
    AtomHoverMaterial,
    AtomLines,
    AtomBridge,
    AtomOpen,
    AtomClose,
    AtomEnter,
    AtomMask,
    AtomD,
    AtomViewBox,
    AtomEvenOdd,
    AtomAttach,
    AtomFont,
    AtomFilled,
    AtomRotate,
    AtomLoop,
    AtomTrail,
    AtomAudio,
    AtomPlaying,
    AtomSpeed,
    AtomOnHover,
    AtomOnPress,
    AtomOnGesture,
    AtomOnKey,
    AtomOnOutsidePress,
    AtomPressScale,
    AtomPressOpacity,
    AtomPressFill,
    AtomPressAnimate,
    AtomHoverDelay,
    AtomHoverGrace,
    AtomGesture,
    AtomGestureEvents,
    AtomFocusable,
    AtomFocusRing,
    AtomKeys,
    AtomScrollMomentum,
    AtomAppear,
    AtomExit,
    AtomOnCommit,
    AtomOnCancel,
    AtomOnFocus,
    AtomMaxLength,
    AtomMultiline,
    AtomFocus,
    AtomThumbnail,
    AtomAccepts,
    AtomOnDrop,
    AtomOnDropHover,
    AtomDragItems,
    AtomOnDragOut,
    AtomTexture,
    AtomBlurRadius,
    AtomSaturation,
    AtomManipulationCommit,
    AtomDecorative,
    AtomEffect,
    AtomManipulationFollow,
    AtomReveal,
    AtomMorph,
    AtomCursor,
    AtomShadowOffset,
    AtomPulse,
    AtomBackdrop,
    AtomRim,
    AtomGradient,
    AtomFollow,
    AtomHit,
    AtomFollowRadius,
    AtomEditable,
    AtomWrap,
    AtomMarquee,
    AtomFontSmoothing,
    AtomLetterSpacing,
    AtomLineHeight,
    AtomBlend,
    AtomLight,
    AtomShape,
    AtomThickness,
    AtomSpectrum,
    AtomId,
    AtomView,
    AtomProps,
    AtomCount
};

struct Name {
    const char *text;
    size_t length;
};

const Name atomNames[AtomCount] = {
    {"kind", 4}, {"key", 3}, {"axis", 4}, {"w", 1}, {"h", 1}, {"grow", 4}, {"gap", 3}, {"pad", 3}, {"center", 6}, {"stretch", 7},
    {"fill", 4}, {"border", 6}, {"borderWidth", 11}, {"radius", 6}, {"opacity", 7}, {"text", 4}, {"reserve", 7},
    {"style", 5}, {"color", 5}, {"name", 4}, {"value", 5}, {"onClick", 7}, {"hover", 5},
    {"animate", 7}, {"app", 3}, {"popout", 6}, {"source", 6}, {"values", 6}, {"fps", 3},
    {"align", 5}, {"target", 6}, {"menu", 4}, {"preview", 7}, {"drag", 4}, {"drop", 4},
    {"dx", 2}, {"dy", 2}, {"scale", 5}, {"shadow", 6}, {"shadowRadius", 12}, {"onRightClick", 12},
    {"onScroll", 8}, {"size", 4}, {"weight", 6}, {"maxWidth", 8},
    {"window", 6}, {"pid", 3}, {"placeholder", 11}, {"hoverScale", 10}, {"hoverOpacity", 12}, {"help", 4},
    {"image", 5}, {"onChange", 8}, {"scroll", 6}, {"material", 8}, {"hoverAnimate", 12},
    {"hoverMaterial", 13}, {"lines", 5}, {"bridge", 6}, {"open", 4}, {"close", 5}, {"enter", 5}, {"mask", 4}, {"d", 1}, {"viewBox", 7},
    {"evenOdd", 7}, {"attach", 6}, {"font", 4}, {"filled", 6}, {"rotate", 6}, {"loop", 4}, {"trail", 5}, {"audio", 5}, {"playing", 7}, {"speed", 5},
    {"onHover", 7}, {"onPress", 7}, {"onGesture", 9}, {"onKey", 5}, {"onOutsidePress", 14},
    {"pressScale", 10}, {"pressOpacity", 12}, {"pressFill", 9}, {"pressAnimate", 12},
    {"hoverDelay", 10}, {"hoverGrace", 10}, {"gesture", 7}, {"gestureEvents", 13},
    {"focusable", 9}, {"focusRing", 9}, {"keys", 4}, {"scrollMomentum", 14}, {"appear", 6}, {"exit", 4},
    {"onCommit", 8}, {"onCancel", 8}, {"onFocus", 7}, {"maxLength", 9}, {"multiline", 9}, {"focus", 5},
    {"thumbnail", 9}, {"accepts", 7}, {"onDrop", 6}, {"onDropHover", 11}, {"dragItems", 9}, {"onDragOut", 9}, {"texture", 7}, {"blurRadius", 10}, {"saturation", 10},
    {"manipulationCommit", 18}, {"decorative", 10}, {"effect", 6},
    {"manipulationFollow", 18}, {"reveal", 6}, {"morph", 5}, {"cursor", 6},
    {"shadowOffset", 12}, {"pulse", 5}, {"backdrop", 8}, {"rim", 3}, {"gradient", 8},
    {"follow", 6}, {"hit", 3}, {"followRadius", 12},
    {"editable", 8}, {"wrap", 4}, {"marquee", 7}, {"fontSmoothing", 13},
    {"letterSpacing", 13}, {"lineHeight", 10},
    {"blend", 5}, {"light", 5}, {"shape", 5}, {"thickness", 9}, {"spectrum", 8},
    {"id", 2}, {"view", 4}, {"props", 5},
};

struct AtomSet {
    uint64_t words[AtomCount / 64 + 1]{};

    constexpr AtomSet() = default;
    constexpr AtomSet(std::initializer_list<int> atoms) {
        for (int atom : atoms) { insert(atom); }
    }

    constexpr void insert(int atom) {
        words[static_cast<unsigned>(atom) / 64] |= 1ull << (static_cast<unsigned>(atom) % 64);
    }

    constexpr bool contains(int atom) const {
        return (words[static_cast<unsigned>(atom) / 64] >> (static_cast<unsigned>(atom) % 64) & 1) != 0;
    }

    bool empty() const {
        uint64_t any = 0;
        for (uint64_t word : words) { any |= word; }
        return any == 0;
    }

    constexpr AtomSet operator|(const AtomSet &other) const {
        AtomSet result = *this;
        for (size_t index = 0; index < std::size(words); index++) { result.words[index] |= other.words[index]; }
        return result;
    }
};

struct ElementType {
    const char *name;
    AtomSet fields;
};

constexpr AtomSet hostFields{AtomKind, AtomAxis, AtomId, AtomView, AtomProps};
constexpr AtomSet offsetFields{AtomAlign, AtomDx, AtomDy};
constexpr AtomSet commonFields = hostFields | offsetFields | AtomSet{
    AtomKey, AtomWidth, AtomHeight, AtomGrow, AtomFill, AtomBorder, AtomBorderWidth, AtomRadius, AtomOpacity,
    AtomOnClick, AtomHover, AtomAnimate, AtomPopout, AtomTarget, AtomMenu, AtomPreview, AtomDrag, AtomDrop, AtomScale,
    AtomShadow, AtomShadowRadius, AtomOnRightClick, AtomOnScroll, AtomHoverScale, AtomHoverOpacity, AtomHelp,
    AtomScroll, AtomMaterial, AtomHoverAnimate, AtomHoverMaterial, AtomBridge, AtomOpen, AtomClose, AtomEnter,
    AtomAttach, AtomRotate, AtomLoop, AtomTrail, AtomOnHover, AtomOnPress, AtomOnGesture, AtomOnKey,
    AtomOnOutsidePress, AtomPressScale, AtomPressOpacity, AtomPressFill, AtomPressAnimate, AtomHoverDelay,
    AtomHoverGrace, AtomGesture, AtomGestureEvents, AtomFocusable, AtomFocusRing, AtomKeys, AtomScrollMomentum,
    AtomAppear, AtomExit, AtomAccepts, AtomOnDrop, AtomOnDropHover, AtomDragItems, AtomOnDragOut, AtomBlurRadius,
    AtomSaturation, AtomManipulationCommit, AtomDecorative, AtomEffect, AtomManipulationFollow, AtomReveal, AtomMorph,
    AtomCursor, AtomShadowOffset, AtomPulse,
};
constexpr AtomSet stackFields = commonFields | AtomSet{AtomPadding};
constexpr AtomSet boxFields = stackFields | AtomSet{AtomGap, AtomCenter, AtomStretch};
constexpr AtomSet textFields{AtomText, AtomStyle, AtomFont, AtomSize, AtomWeight, AtomColor, AtomWrap};
constexpr ElementType elementTypes[] = {
    {"ui.row", boxFields | AtomSet{AtomMarquee, AtomMaxWidth}},
    {"ui.column", boxFields},
    {"ui.stack", stackFields},
    {"ui.box", boxFields},
    {"ui.text", commonFields | textFields
        | AtomSet{AtomReserve, AtomFilled, AtomLines, AtomMaxWidth, AtomFontSmoothing, AtomLetterSpacing,
            AtomLineHeight}},
    {"ui.symbol", commonFields | AtomSet{AtomName, AtomSize, AtomWeight, AtomColor}},
    {"ui.icon", commonFields | AtomSet{AtomApp, AtomWindow, AtomPid, AtomPlaceholder, AtomSize, AtomWeight, AtomColor}},
    {"ui.image", commonFields | AtomSet{AtomImage, AtomThumbnail, AtomPlaying, AtomSpeed}},
    {"ui.progress", commonFields | AtomSet{AtomValue, AtomColor}},
    {"ui.shader", commonFields
        | AtomSet{AtomSource, AtomTexture, AtomValues, AtomFps, AtomAudio, AtomMask}},
    {"ui.slider", commonFields | AtomSet{AtomValue, AtomColor, AtomOnChange}},
    {"ui.path", commonFields | AtomSet{AtomD, AtomViewBox, AtomEvenOdd, AtomMask}},
    {"ui.input", commonFields | textFields
        | AtomSet{AtomPlaceholder, AtomMultiline, AtomEditable, AtomMaxLength, AtomFocus, AtomOnChange,
            AtomOnCommit, AtomOnCancel, AtomOnFocus}},
    {"ui.glass", hostFields | offsetFields | AtomSet{
        AtomKey, AtomWidth, AtomHeight, AtomGrow, AtomPadding, AtomScale, AtomRotate, AtomOpacity, AtomAnimate,
        AtomOpen, AtomClose, AtomEnter, AtomAppear, AtomExit, AtomMorph, AtomFill, AtomBlurRadius, AtomSaturation,
        AtomShadow, AtomShadowRadius, AtomShadowOffset, AtomBlend, AtomBackdrop, AtomRim, AtomGradient, AtomPulse,
        AtomLight}},
    {"ui.shape", hostFields | offsetFields | AtomSet{
        AtomKey, AtomWidth, AtomHeight, AtomRadius, AtomShape, AtomThickness, AtomAnimate, AtomRotate, AtomReveal,
        AtomFollow, AtomFollowRadius, AtomHit, AtomMorph, AtomSpectrum}},
};

struct FieldCheck {
    AtomSet seen;
    AtomSet wrong;
    int atom = AtomCount;
    int partAtom = AtomCount;
    const char *part = nullptr;

    void read(int next) {
        atom = next < 0 ? AtomCount : next;
        seen.insert(atom);
    }

    void reject(lua_State *L, int index, const char *name = nullptr) {
        if (!lua_toboolean(L, index)) { return; }
        wrong.insert(atom);
        if (name != nullptr) {
            part = name;
            partAtom = atom;
        }
    }

    AtomSet mistakes(const AtomSet &fields, bool placesOffsets) const {
        AtomSet result = wrong;
        for (size_t index = 0; index < std::size(result.words); index++) {
            uint64_t unused = ~fields.words[index] | (placesOffsets ? 0 : offsetFields.words[index]);
            result.words[index] |= seen.words[index] & unused;
        }
        return result;
    }
};

static_assert(sizeof(omni_wire_node) == 464);
static_assert(offsetof(omni_wire_node, resource_drag_ref) == 392);
static_assert(offsetof(omni_wire_node, resource_drag_action) == 396);
static_assert(offsetof(omni_wire_node, resource_image_ref) == 368);
static_assert(offsetof(omni_wire_node, texture_ref) == 388);
static_assert(offsetof(omni_wire_node, manipulation_commit) == 408);
static_assert(offsetof(omni_wire_node, effect_ref) == 412);
static_assert(offsetof(omni_wire_node, behavior_flags) == 416);
static_assert(offsetof(omni_wire_node, manipulation_follow) == 420);
static_assert(offsetof(omni_wire_node, reveal) == 424);
static_assert(offsetof(omni_wire_node, morph) == 428);
static_assert(offsetof(omni_wire_node, shape_follow) == 432);
static_assert(offsetof(omni_wire_node, pulse) == 440);
static_assert(offsetof(omni_wire_node, shadow_offset_y) == 460);

constexpr uint32_t bodyRecipeFields = 1u << 30;
constexpr uint32_t shapeRecipeFields = 1u << 31;

const Name axisNames[] = {{"row", 3}, {"column", 6}, {"stack", 5}};
const Name roleNames[] = {
    {"background", 10}, {"surface", 7}, {"elevatedSurface", 15}, {"foreground", 10},
    {"secondaryForeground", 19}, {"mutedForeground", 15}, {"border", 6}, {"accent", 6},
    {"accentForeground", 16}, {"success", 7}, {"warning", 7}, {"error", 5},
    {"focus", 5}, {"shadow", 6}, {"scrim", 5}, {"badge", 5}, {"red", 3}, {"orange", 6}, {"yellow", 6},
    {"green", 5}, {"mint", 4}, {"teal", 4}, {"cyan", 4}, {"blue", 4}, {"indigo", 6}, {"purple", 6}, {"pink", 4},
    {"brown", 5}, {"gray", 4}, {"highestSurface", 14}, {"accentContainer", 15}, {"accentContainerForeground", 25},
    {"secondaryAccent", 15}, {"secondaryContainer", 18}, {"secondaryContainerForeground", 28}, {"tertiaryAccent", 14},
    {"tertiaryContainer", 17}, {"tertiaryContainerForeground", 27},
};
constexpr size_t roleCount = sizeof roleNames / sizeof roleNames[0];
constexpr uint16_t firstRoleAtZeroOpacity = 1;
const Name styleNames[] = {{"body", 4}, {"bold", 4}, {"mono", 4}, {"small", 5}, {"caption", 7}, {"rounded", 7}};
constexpr size_t styleCount = sizeof styleNames / sizeof styleNames[0];
const Name fontNames[] = {{"system", 6}};
constexpr size_t fontCount = sizeof fontNames / sizeof fontNames[0];
static_assert(fontCount == OMNI_STYLE_FONT_CUSTOM);
constexpr size_t maximumUnknownFonts = 16;
constexpr size_t maximumFontReport = 128;
const Name weightNames[] = {
    {"ultraLight", 10}, {"thin", 4}, {"light", 5}, {"regular", 7}, {"medium", 6},
    {"semibold", 8}, {"bold", 4}, {"heavy", 5}, {"black", 5},
};
const Name materialNames[] = {
    {"none", 4}, {"ultraThin", 9}, {"thin", 4}, {"regular", 7}, {"thick", 5}, {"ultraThick", 10}, {"bar", 3},
    {"popover", 7}, {"glass", 5}, {"clear", 5},
};
constexpr size_t materialCount = sizeof materialNames / sizeof materialNames[0];
static_assert(materialCount == OMNI_MATERIAL_CLEAR + 1);
const Name motionNames[] = {{"none", 4}, {"spring", 6}, {"bouncy", 6}, {"smooth", 6}, {"ease", 4}};
const Name curveNames[] = {
    {"linear", 6}, {"easeIn", 6}, {"easeOut", 7}, {"easeInOut", 9}, {"back", 4},
    {"standard", 8}, {"standardAccel", 13}, {"standardDecel", 13},
    {"emphasized", 10}, {"emphasizedAccel", 15}, {"emphasizedDecel", 15},
    {"fastSpatial", 11}, {"spatial", 7}, {"slowSpatial", 11},
    {"fastEffects", 11}, {"effects", 7}, {"slowEffects", 11},
};
const uint8_t curveHundredths[] = {20, 20, 20, 20, 20, 40, 40, 40, 40, 40, 40, 35, 50, 65, 15, 20, 30};
constexpr size_t curveCount = sizeof curveNames / sizeof curveNames[0];
constexpr uint8_t defaultCurve = 3;
const Name alignNames[] = {
    {"center", 6}, {"leading", 7}, {"trailing", 8}, {"top", 3}, {"bottom", 6},
    {"topLeading", 10}, {"topTrailing", 11}, {"bottomLeading", 13}, {"bottomTrailing", 14},
};
const uint16_t alignValues[] = {0, 1, 2, 4, 8, 5, 6, 9, 10};

constexpr size_t maximumNodes = 4096;
constexpr size_t maximumLogs = 32;
constexpr double maximumExtent = 1.0e6;
constexpr double maximumDuration = 30;
constexpr double maximumLetterSpacing = 100;
constexpr double minimumLineHeight = 1;
constexpr double maximumLineHeight = 655;
constexpr int maximumDepth = 64;
constexpr uint32_t maximumEncodeSteps = 65536;
constexpr int maximumValueDepth = 16;
constexpr size_t maximumSelections = 256;
constexpr int actionsIndex = 2;
constexpr unsigned viewCount = OMNI_VIEW_NONE;
const char *const viewEntries[viewCount] = {"render", "popout", "window"};
const char *const missingEntries[viewCount] = {
    "the widget does not define a render function",
    "the widget does not define a popout function",
    "the widget does not define a window function",
};

uint64_t fnv1a(const char *s, size_t length) {
    uint64_t hash = 0xcbf29ce484222325ull;
    for (size_t i = 0; i < length; i++) {
        hash ^= static_cast<uint8_t>(s[i]);
        hash *= 0x100000001b3ull;
    }
    return hash;
}

int nameIndex(const Name *names, size_t count, const char *s, size_t length) {
    for (size_t i = 0; i < count; i++) {
        if (names[i].length == length && std::memcmp(names[i].text, s, length) == 0) {
            return static_cast<int>(i);
        }
    }
    return -1;
}

}

namespace omni_detail {

struct DataSelection {
    uint64_t root = 0;
    std::array<int, maximumValueDepth + 1> path;
    int count = 0;
    int value = LUA_NOREF;

    DataSelection() {
        path.fill(LUA_NOREF);
    }
};

struct UnitMount {
    size_t offset;
    uint64_t unit;
    int contextRef = LUA_NOREF;
};

struct ResourceRead {
    omni_owner_token owner;
    omni_resource_id id;
};

bool sameResource(const ResourceRead &left, const ResourceRead &right) {
    return left.owner.generation == right.owner.generation && left.owner.owner == right.owner.owner
        && left.owner.epoch == right.owner.epoch && std::memcmp(left.id.bytes, right.id.bytes, 16) == 0;
}

struct ViewOutput {
    std::vector<UnitMount> mounts;
    std::vector<omni_wire_node> nodes;
    std::vector<uint8_t> output;
    int actionsRef = LUA_NOREF;
    std::vector<uint32_t> activities;
    std::vector<ResourceRead> resources;
    std::vector<DataSelection> selections;
    uint64_t deps = 0;
    uint64_t broadDeps = 0;
    bool ready = false;

};

struct ActionPublication {
    uint32_t first = 0;
    uint32_t count = 0;
    int ref = LUA_NOREF;
};

struct RenderUnit {
    uint64_t id = 0;
    omni_owner_token owner{};
    std::string name;
    int functionRef = LUA_NOREF;
    int contextRef = LUA_NOREF;
    ViewOutput cache;
    std::array<ActionPublication, OMNI_ACTION_HISTORY> actions{};
    int valueRef = LUA_NOREF;
    omni_status failure = OMNI_OK;
    std::vector<std::string> problems;
    bool failing = false;
    bool live = true;
    bool actionDirty = false;
    bool actionChanged = false;
    bool dirty = true;
    uint64_t visited = 0;
    uint64_t attempted = 0;
};

struct MountInput {
    uint64_t unit;
    int functionRef = LUA_NOREF;
    int contextRef = LUA_NOREF;
};

struct RetainedSurface {
    RenderUnit root;
    std::vector<MountInput> pendingInputs;
    std::map<uint32_t, RenderUnit *> actions;
    std::unordered_map<uint64_t, std::unique_ptr<RenderUnit>> units;
    ViewOutput scratch;
    uint64_t nextUnit = 1;
    uint64_t pass = 0;
    bool active = false;
    bool visible = true;
    bool assemble = false;
    bool forcePublish = false;
};

}

struct omni_instance {
    omni_vm *vm = nullptr;
    uint32_t id = 0;
    lua_State *thread = nullptr;
    int threadRef = LUA_NOREF;
    int ctxRef = LUA_NOREF;
    int dataRef = LUA_NOREF;
    int stateRef = LUA_NOREF;
    uint64_t deps = 0;
    uint32_t actionCount = 0;
    int componentContextIndex = 0;
    ViewOutput views[viewCount];
    ViewOutput *encoding = nullptr;
    RetainedSurface retained[viewCount];
    RetainedSurface *retaining = nullptr;
    std::unordered_map<uint32_t, std::unique_ptr<RenderUnit>> activities;
    uint64_t activityRevision = 0;
    uint32_t activityEvaluating = 0;
    uint64_t pendingActivityData = 0;
    uint64_t activityPass = 0;
    bool handling = false;
    const omni_flex_command_sink *flexCommandSink = nullptr;
    std::vector<std::string> messages[2];
};

namespace omni_detail {

void storeMessage(lua_State *L, omni_instance *instance, omni_message_kind kind, const char *text, size_t length);

}

namespace {

omni_instance *scriptInstance(lua_State *L);

struct ComponentOwnerScope {
    lua_State *L;
    ShellPackage &package;
    int previous;
    omni_owner_token previousOwner;

    ComponentOwnerScope(lua_State *state, ShellPackage &value, int index)
         : L(state), package(value), previous(value.componentOwnerRef), previousOwner(scriptOwner(state)) {
        int next = index == 0 ? LUA_NOREF : lua_ref(L, index);
        try {
            switchScriptOwner(L, index);
        } catch (...) {
            lua_unref(L, next);
            throw;
        }
        package.componentOwnerRef = next;
    }

    ~ComponentOwnerScope() {
        lua_unref(L, package.componentOwnerRef);
        package.componentOwnerRef = previous;
        restoreScriptOwner(L, previousOwner);
    }
};

struct ComponentEncodeScope {
    omni_instance *instance;
    int previous;

    ComponentEncodeScope(omni_instance *value, int index) : instance(value), previous(value->componentContextIndex) {
        instance->componentContextIndex = index;
    }

    ~ComponentEncodeScope() {
        instance->componentContextIndex = previous;
    }
};

void clearSelections(lua_State *L, ViewOutput &view) {
    for (DataSelection &selection : view.selections) {
        for (int index = 0; index < selection.count; index++) {
            lua_unref(L, selection.path[index]);
        }
        lua_unref(L, selection.value);
    }
    view.selections.clear();
    view.deps = 0;
    view.broadDeps = 0;
    view.ready = false;
}

uint32_t unsignedValue(lua_State *L, int index, double maximum) {
    double value = lua_tonumber(L, index);
    if (!(value > 0)) {
        return 0;
    }
    return static_cast<uint32_t>(value >= maximum ? maximum : value);
}

double numberValue(lua_State *L, int index, FieldCheck &check) {
    int valid = 0;
    double value = lua_tonumberx(L, index, &valid);
    if (valid != 0 && std::isfinite(value)) {
        return value;
    }
    check.reject(L, index);
    return 0;
}

float floatValue(lua_State *L, int index, FieldCheck &check) {
    return static_cast<float>(std::clamp(numberValue(L, index, check), -maximumExtent, maximumExtent));
}

float durationValue(lua_State *L, int index, FieldCheck &check) {
    return static_cast<float>(std::clamp(numberValue(L, index, check), 0.0, maximumDuration));
}

uint8_t enumValue(lua_State *L, int index, const Name *names, size_t count, FieldCheck &check);

constexpr size_t motionPresets = sizeof motionNames / sizeof motionNames[0];

uint8_t easeMotion(double seconds) {
    double hundredths = std::round(seconds * 100.0);
    if (!std::isfinite(hundredths) || hundredths < 1) {
        return 0;
    }
    return static_cast<uint8_t>(motionPresets - 1 + std::fmin(hundredths, 255.0 - (motionPresets - 1)));
}

uint8_t motionValue(lua_State *L, int index, FieldCheck &check) {
    if (lua_type(L, index) != LUA_TNUMBER) {
        return enumValue(L, index, motionNames, motionPresets, check);
    }
    return easeMotion(numberValue(L, index, check));
}

uint8_t enumValue(lua_State *L, int index, const Name *names, size_t count, FieldCheck &check) {
    int type = lua_type(L, index);
    if (type == LUA_TSTRING) {
        size_t length = 0;
        const char *s = lua_tolstring(L, index, &length);
        int found = nameIndex(names, count, s, length);
        if (found >= 0) {
            return static_cast<uint8_t>(found);
        }
    }
    double value = type == LUA_TNUMBER ? lua_tonumber(L, index) : -1;
    if (value >= 0 && value < static_cast<double>(count)) {
        return static_cast<uint8_t>(value);
    }
    check.reject(L, index);
    return value > 0 ? static_cast<uint8_t>(count - 1) : 0;
}

void reportFont(lua_State *L, omni_instance *instance, const char *name, size_t length) {
    if (instance->messages[OMNI_MESSAGE_LOG].size() >= maximumLogs) {
        return;
    }
    char text[maximumFontReport];
    int written = name == nullptr
        ? std::snprintf(text, sizeof text, "font names are limited to %u bytes; using the system font",
              OMNI_FONT_NAME_LIMIT)
        : std::snprintf(text, sizeof text, "font \"%.*s\" was not found; using the system font",
              static_cast<int>(length), name);
    storeMessage(L, instance, OMNI_MESSAGE_LOG, text, std::min(static_cast<size_t>(std::max(written, 0)), sizeof text - 1));
}

uint8_t fontValue(lua_State *L, int index, omni_instance *instance, FieldCheck &check) {
    if (lua_type(L, index) != LUA_TSTRING) {
        return enumValue(L, index, fontNames, fontCount, check);
    }
    size_t length = 0;
    const char *name = lua_tolstring(L, index, &length);
    int alias = nameIndex(fontNames, fontCount, name, length);
    if (alias >= 0) {
        return static_cast<uint8_t>(alias);
    }
    omni_vm *vm = instance->vm;
    if (length > OMNI_FONT_NAME_LIMIT) {
        if (!vm->longFontReported) {
            vm->longFontReported = true;
            reportFont(L, instance, nullptr, 0);
        }
        return 0;
    }
    auto matches = [&](const std::string &family) {
        return family.size() == length && std::memcmp(family.data(), name, length) == 0;
    };
    for (const auto &[family, id] : vm->fonts) {
        if (matches(family)) {
            return id;
        }
    }
    if (vm->unknownFonts.size() >= maximumUnknownFonts
        || std::any_of(vm->unknownFonts.begin(), vm->unknownFonts.end(), matches)) {
        return 0;
    }
    bool stored = true;
    try {
        vm->unknownFonts.emplace_back(name, length);
    } catch (...) {
        stored = false;
    }
    if (!stored) {
        luaL_error(L, "not enough memory");
    }
    reportFont(L, instance, name, length);
    return 0;
}

void countSteps(lua_State *L, omni_instance *instance, size_t steps) {
    uint32_t &count = instance->vm->encodeSteps;
    count += static_cast<uint32_t>(std::min(steps, static_cast<size_t>(maximumEncodeSteps) + 1));
    if (count > maximumEncodeSteps) {
        luaL_error(L, "tree encode exceeded %u steps", maximumEncodeSteps);
    }
}

uint32_t internValue(lua_State *L, int index, omni_instance *instance);
uint32_t internString(lua_State *L, const char *s, size_t length, omni_instance *instance);

template <typename Number>
void appendNumber(lua_State *L, std::string &result, Number value) {
    char buffer[64];
    if (value == 0) value = 0;
    auto encoded = std::to_chars(buffer, buffer + sizeof buffer, value);
    if (encoded.ec != std::errc{}) { luaL_error(L, "motion number cannot be encoded"); }
    result.append(buffer, encoded.ptr);
}

bool readSpring(lua_State *L, omni_wire_node &node, omni_instance *instance) {
    if (!lua_istable(L, -1)) return false;
    luaL_checkstack(L, 2, "spring");
    int table = lua_gettop(L);
    lua_rawgetfield(L, table, "response");
    lua_rawgetfield(L, table, "bounce");
    if (lua_isnil(L, -2) && lua_isnil(L, -1)) {
        lua_pop(L, 2);
        return false;
    }
    double response = lua_tonumber(L, -2);
    double bounce = lua_isnil(L, -1) ? 0 : lua_tonumber(L, -1);
    if (lua_type(L, -2) != LUA_TNUMBER || !std::isfinite(response) || response < 0.05 || response > 2.5) {
        luaL_error(L, "spring response must be a finite number between 0.05 and 2.5");
    }
    if ((!lua_isnil(L, -1) && lua_type(L, -1) != LUA_TNUMBER) || !std::isfinite(bounce) || bounce < 0 || bounce > 0.95) {
        luaL_error(L, "spring bounce must be a finite number between 0 and 0.95");
    }
    lua_pop(L, 2);
    for (const char *field : {"duration", "curve"}) {
        lua_rawgetfield(L, table, field);
        if (!lua_isnil(L, -1)) { luaL_error(L, "a spring cannot also specify %s", field); }
        lua_pop(L, 1);
    }
    std::string recipe = "spring:";
    recipe.reserve(96);
    appendNumber(L, recipe, response);
    recipe += ':';
    appendNumber(L, recipe, bounce);
    if (recipe.size() > 96) { luaL_error(L, "spring recipe exceeds its size limit"); }
    node.motion = 1;
    node.motion_curve = OMNI_CURVE_CUSTOM;
    node.motion_curve_ref = internString(L, recipe.data(), recipe.size(), instance);
    return true;
}

uint8_t readCurve(lua_State *L, uint32_t &ref, omni_instance *instance) {
    ref = 0;
    if (lua_type(L, -1) == LUA_TSTRING) {
        size_t length = 0;
        const char *s = lua_tolstring(L, -1, &length);
        int found = nameIndex(curveNames, curveCount, s, length);
        return found < 0 ? 0 : static_cast<uint8_t>(found + 1);
    }
    if (!lua_istable(L, -1)) {
        return 0;
    }
    constexpr int maximumPoints = 48;
    int count = lua_objlen(L, -1);
    if (count > maximumPoints || (count != 4 && (count == 0 || count % 6 != 0))) {
        luaL_error(L, "curve must be a curve name, 4 numbers, or 6 numbers per segment");
    }
    char buffer[maximumPoints * 16];
    size_t length = 0;
    for (int i = 1; i <= count; i++) {
        lua_rawgeti(L, -1, i);
        double value = lua_tonumber(L, -1);
        if (lua_type(L, -1) != LUA_TNUMBER || !std::isfinite(value)) {
            luaL_error(L, "curve points must be numbers");
        }
        lua_pop(L, 1);
        if (i > 1) buffer[length++] = ',';
        if (value == 0) value = 0;
        auto encoded = std::to_chars(buffer + length, buffer + sizeof buffer, value, std::chars_format::general, 6);
        if (encoded.ec != std::errc{}) { luaL_error(L, "curve exceeds its encoded size limit"); }
        length = static_cast<size_t>(encoded.ptr - buffer);
    }
    ref = internString(L, buffer, length, instance);
    return OMNI_CURVE_CUSTOM;
}

void readLoop(lua_State *L, omni_wire_node &node, omni_instance *instance, FieldCheck &check) {
    if (!lua_istable(L, -1)) {
        luaL_error(L, "loop must be a table such as { rotate = { 0, 360, 20 } }");
    }
    char buffer[160];
    size_t length = 0;
    for (const char *channel : {"dx", "dy", "rotate"}) {
        lua_rawgetfield(L, -1, channel);
        if (lua_istable(L, -1)) {
            double values[3];
            for (int i = 0; i < 3; i++) {
                lua_rawgeti(L, -1, i + 1);
                values[i] = lua_tonumber(L, -1);
                if (lua_type(L, -1) != LUA_TNUMBER || !std::isfinite(values[i])) {
                    luaL_error(L, "loop.%s must be { from, to, seconds }", channel);
                }
                lua_pop(L, 1);
            }
            if (std::strcmp(channel, "rotate") == 0 && std::fabs(values[1] - values[0]) > 3600) {
                luaL_error(L, "loop.rotate turns at most 3600 degrees");
            }
            if (values[2] > 0) {
                length += static_cast<size_t>(std::snprintf(
                    buffer + length, sizeof buffer - length, "%s%s %.6g %.6g %.6g",
                    length > 0 ? ";" : "", channel, values[0], values[1], values[2]
                ));
            }
        } else {
            check.reject(L, -1, channel);
        }
        lua_pop(L, 1);
    }
    lua_rawgetfield(L, -1, "paused");
    bool paused = lua_toboolean(L, -1);
    lua_pop(L, 1);
    node.options = static_cast<uint8_t>(
        paused ? node.options | OMNI_NODE_OPTION_LOOP_PAUSED : node.options & ~OMNI_NODE_OPTION_LOOP_PAUSED
    );
    node.loop = length > 0 ? internString(L, buffer, std::min(length, sizeof buffer - 1), instance) : 0;
}

void readAnimate(lua_State *L, omni_wire_node &node, omni_instance *instance, FieldCheck &check) {
    node.motion_curve = 0;
    node.motion_curve_ref = 0;
    if (readSpring(L, node, instance)) return;
    if (lua_type(L, -1) == LUA_TSTRING || lua_istable(L, -1)) {
        bool table = lua_istable(L, -1);
        if (table) {
            lua_rawgetfield(L, -1, "curve");
        }
        uint8_t curve = readCurve(L, node.motion_curve_ref, instance);
        if (table) {
            if (curve == 0) { check.reject(L, -1, "curve"); }
            lua_pop(L, 1);
        }
        if (curve != 0 || table) {
            node.motion_curve = curve;
            double seconds = curve > 0 && curve <= curveCount ? curveHundredths[curve - 1] / 100.0 : 0.2;
            if (table) {
                lua_rawgetfield(L, -1, "duration");
                if (lua_type(L, -1) == LUA_TNUMBER) {
                    seconds = lua_tonumber(L, -1);
                } else {
                    check.reject(L, -1, "duration");
                }
                lua_pop(L, 1);
            }
            node.motion = easeMotion(seconds);
            return;
        }
    }
    node.motion = motionValue(L, -1, check);
}

float enterNumber(lua_State *L, const char *key, float fallback, FieldCheck &check) {
    lua_rawgetfield(L, -1, key);
    float value = fallback;
    if (lua_type(L, -1) == LUA_TNUMBER) {
        value = floatValue(L, -1, check);
    } else {
        check.reject(L, -1, key);
    }
    lua_pop(L, 1);
    return value;
}

uint8_t enterFraction(lua_State *L, const char *key, uint8_t fallback, FieldCheck &check) {
    float value = enterNumber(L, key, fallback / 255.0f, check);
    return static_cast<uint8_t>(std::lround(std::clamp(value, 0.0f, 1.0f) * 255));
}

void readEnter(lua_State *L, omni_wire_node &node, omni_instance *instance, FieldCheck &check) {
    if (!lua_istable(L, -1)) {
        luaL_error(L, "enter must be a table such as { opacity = 0, from = 0.5 }");
    }
    countSteps(L, instance, 8);
    node.enter_opacity = std::clamp(enterNumber(L, "opacity", 1, check), 0.0f, 1.0f);
    node.enter_scale = std::fmax(0.0f, enterNumber(L, "scale", 1, check));
    node.enter_dx = enterNumber(L, "dx", 0, check);
    node.enter_dy = enterNumber(L, "dy", 0, check);
    node.enter_stretch = std::fmax(0.0f, enterNumber(L, "stretch", 0, check));
    node.enter_from = enterFraction(L, "from", 0, check);
    node.enter_to = enterFraction(L, "to", 255, check);
    lua_rawgetfield(L, -1, "curve");
    uint8_t curve = readCurve(L, node.enter_curve_ref, instance);
    if (curve == 0) { check.reject(L, -1, "curve"); }
    lua_pop(L, 1);
    node.enter_curve = curve == 0 ? defaultCurve : curve;
    lua_rawgetfield(L, -1, "d");
    node.enter_path = internValue(L, -1, instance);
    lua_pop(L, 1);
}

uint32_t internValue(lua_State *L, int index, omni_instance *instance) {
    ShellPackage &package = instance->vm->package;
    const char *s = nullptr;
    size_t length = 0;
    char buffer[32];
    switch (lua_type(L, index)) {
    case LUA_TSTRING:
        s = lua_tolstring(L, index, &length);
        break;
    case LUA_TNUMBER:
        length = static_cast<size_t>(std::snprintf(buffer, sizeof buffer, "%.14g", lua_tonumber(L, index)));
        s = buffer;
        break;
    default:
        return 0;
    }
    return internString(L, s, length, instance);
}

uint32_t internString(lua_State *L, const char *s, size_t length, omni_instance *instance) {
    ShellPackage &package = instance->vm->package;
    countSteps(L, instance, length >> 6);
    bool added = false;
    uint32_t id = package.strings.intern(s, length, added);
    if (added) {
        omni_wire_string record{id, static_cast<uint32_t>(length)};
        auto *bytes = reinterpret_cast<const uint8_t *>(&record);
        package.pendingStrings.insert(package.pendingStrings.end(), bytes, bytes + sizeof record);
        package.pendingStrings.insert(package.pendingStrings.end(), s, s + length);
        package.pendingStrings.resize((package.pendingStrings.size() + 3) & ~size_t(3), 0);
        package.pendingCount++;
    }
    return id;
}

uint64_t keyValue(lua_State *L, int index, omni_instance *instance) {
    switch (lua_type(L, index)) {
    case LUA_TSTRING: {
        size_t length = 0;
        const char *s = lua_tolstring(L, index, &length);
        countSteps(L, instance, length >> 6);
        uint64_t hash = fnv1a(s, length) & ~(3ull << 62);
        return hash == 0 ? 1 : hash;
    }
    case LUA_TNUMBER: {
        double value = lua_tonumber(L, index);
        if (!std::isfinite(value)) {
            return 0;
        }
        value = std::fmax(-4.0e18, std::fmin(4.0e18, value));
        return (static_cast<uint64_t>(static_cast<int64_t>(value)) & ~(3ull << 62)) | (1ull << 62);
    }
    default:
        return 0;
    }
}

uint32_t actionValue(lua_State *L, omni_instance *instance) {
    if (lua_tocfunction(L, -1) == popoutAction) {
        return OMNI_ACTION_POPOUT;
    }
    if (!lua_isfunction(L, -1)) {
        return internValue(L, -1, instance);
    }
    if (!lua_istable(L, actionsIndex)) {
        lua_createtable(L, 4, 0);
        lua_replace(L, actionsIndex);
    }
    if (instance->componentContextIndex != 0) {
        int function = lua_gettop(L);
        lua_createtable(L, 2, 0);
        lua_pushvalue(L, function);
        lua_rawseti(L, -2, 1);
        lua_pushvalue(L, instance->componentContextIndex);
        lua_rawseti(L, -2, 2);
    } else {
        lua_pushvalue(L, -1);
    }
    lua_rawseti(L, actionsIndex, static_cast<int>(++instance->actionCount));
    return OMNI_ACTION_HANDLER | instance->actionCount;
}

uint32_t inputAction(lua_State *L, omni_instance *instance, const char *name) {
    if (lua_isnil(L, -1)) return 0;
    if (!lua_isfunction(L, -1) || lua_tocfunction(L, -1) == popoutAction) {
        luaL_error(L, "%s must be a callback function", name);
    }
    return actionValue(L, instance);
}

int hexDigit(char c) {
    if (c >= '0' && c <= '9') {
        return c - '0';
    }
    if (c >= 'a' && c <= 'f') {
        return c - 'a' + 10;
    }
    if (c >= 'A' && c <= 'F') {
        return c - 'A' + 10;
    }
    return -1;
}

bool hexColor(const char *s, size_t length, uint32_t &packed) {
    if ((length != 7 && length != 9) || s[0] != '#') {
        return false;
    }
    uint32_t value = 0;
    for (size_t i = 1; i < length; i++) {
        int digit = hexDigit(s[i]);
        if (digit < 0) {
            return false;
        }
        value = (value << 4) | static_cast<uint32_t>(digit);
    }
    packed = length == 7 ? (value << 8) | 0xFF : value;
    return true;
}

void colorValue(lua_State *L, uint32_t &packed, uint16_t &role) {
    packed = 0;
    role = 0;
    if (lua_type(L, -1) != LUA_TSTRING) {
        packed = unsignedValue(L, -1, 4294967295.0);
        return;
    }
    size_t length = 0;
    const char *s = lua_tolstring(L, -1, &length);
    if (hexColor(s, length, packed)) {
        return;
    }
    const char *slash = static_cast<const char *>(std::memchr(s, '/', length));
    size_t nameLength = slash ? static_cast<size_t>(slash - s) : length;
    int index = nameIndex(roleNames, roleCount, s, nameLength);
    double alpha = 1;
    if (slash != nullptr) {
        char buffer[32];
        size_t digits = length - nameLength - 1;
        if (digits == 0 || digits >= sizeof buffer) {
            index = -1;
        } else {
            std::memcpy(buffer, slash + 1, digits);
            buffer[digits] = '\0';
            char *end = nullptr;
            alpha = std::strtod(buffer, &end);
            if (end != buffer + digits || !(alpha >= 0 && alpha <= 1)) {
                index = -1;
            }
        }
    }
    if (index < 0) {
        luaL_error(L, "unknown color \"%s\"", s);
    }
    role = static_cast<uint16_t>((index + 1) | (static_cast<int>(std::lround(alpha * 255)) << 8));
}

float inputNumber(lua_State *L, int index, const char *name, double minimum, double maximum) {
    double value = lua_tonumber(L, index);
    if (lua_type(L, index) != LUA_TNUMBER || !std::isfinite(value) || value < minimum || value > maximum) {
        luaL_error(L, "%s must be a finite number between %.6g and %.6g", name, minimum, maximum);
    }
    return static_cast<float>(value);
}

float inputField(lua_State *L, const char *name, float fallback, double minimum, double maximum) {
    lua_rawgetfield(L, -1, name);
    float value = lua_isnil(L, -1) ? fallback : inputNumber(L, -1, name, minimum, maximum);
    lua_pop(L, 1);
    return value;
}

uint8_t inputEnum(lua_State *L, const char *name, const Name *names, size_t count) {
    size_t length = 0;
    const char *value = lua_type(L, -1) == LUA_TSTRING ? lua_tolstring(L, -1, &length) : nullptr;
    int found = value == nullptr ? -1 : nameIndex(names, count, value, length);
    if (found < 0) { luaL_error(L, "invalid %s value", name); }
    return static_cast<uint8_t>(found);
}

void recipeFields(lua_State *L, int table, std::initializer_list<const char *> fields,
                  const char *name, omni_instance *instance) {
    int iterator = 0;
    while ((iterator = lua_rawiter(L, table, iterator)) >= 0) {
        countSteps(L, instance, 1);
        size_t length = 0;
        const char *key = lua_type(L, -2) == LUA_TSTRING ? lua_tolstring(L, -2, &length) : nullptr;
        bool valid = key != nullptr && std::any_of(fields.begin(), fields.end(), [&](const char *field) {
            return std::strlen(field) == length && std::memcmp(field, key, length) == 0;
        });
        if (!valid) {
            const char *field = lua_tolstring(L, -2, nullptr);
            luaL_error(L, "%s contains an unsupported field \"%s\"", name, field == nullptr ? luaL_typename(L, -2) : field);
        }
        lua_pop(L, 2);
    }
}

void recipeAnchor(lua_State *L, float (&anchor)[2], omni_instance *instance) {
    lua_rawgetfield(L, -1, "anchor");
    if (lua_isnil(L, -1)) { lua_pop(L, 1); return; }
    if (!lua_istable(L, -1)) { luaL_error(L, "anchor must contain x and y"); }
    recipeFields(L, lua_gettop(L), {"x", "y"}, "anchor", instance);
    for (int index = 0; index < 2; index++) {
        lua_rawgetfield(L, -1, index == 0 ? "x" : "y");
        anchor[index] = inputNumber(L, -1, "anchor", 0, 1);
        lua_pop(L, 1);
    }
    lua_pop(L, 1);
}

uint32_t readSpringRecipe(lua_State *L, const char *prefix, omni_instance *instance) {
    if (!lua_istable(L, -1)) { luaL_error(L, "%s must be a spring table", prefix); }
    luaL_checkstack(L, 3, "spring recipe");
    recipeFields(L, lua_gettop(L), {"response", "bounce"}, prefix, instance);
    lua_rawgetfield(L, -1, "response");
    float response = inputNumber(L, -1, "spring response", 0.05, 2.5);
    lua_pop(L, 1);
    float bounce = inputField(L, "bounce", 0, 0, 0.95);
    std::string recipe(prefix);
    recipe += ':';
    appendNumber(L, recipe, response);
    recipe += ':';
    appendNumber(L, recipe, bounce);
    return internString(L, recipe.data(), recipe.size(), instance);
}

int recipeList(lua_State *L, int table, int minimum, int maximum, const char *name, omni_instance *instance) {
    if (!lua_istable(L, table)) { luaL_error(L, "%s must be a dense list", name); }
    int count = lua_objlen(L, table);
    if (count < minimum || count > maximum) { luaL_error(L, "%s requires %d to %d entries", name, minimum, maximum); }
    int entries = 0;
    int iterator = 0;
    while ((iterator = lua_rawiter(L, table, iterator)) >= 0) {
        countSteps(L, instance, 1);
        double key = lua_tonumber(L, -2);
        if (lua_type(L, -2) != LUA_TNUMBER || key < 1 || key > count || key != std::trunc(key)) {
            luaL_error(L, "%s must be a dense list", name);
        }
        entries++;
        lua_pop(L, 2);
    }
    if (entries != count) { luaL_error(L, "%s must be a dense list", name); }
    return count;
}

uint64_t recipeKey(lua_State *L, int index, const char *name, omni_instance *instance, bool integer = false) {
    if (lua_type(L, index) == LUA_TSTRING) {
        size_t length = 0;
        lua_tolstring(L, index, &length);
        if (length == 0 || length > 256) { luaL_error(L, "%s requires a key of 1 to 256 bytes", name); }
    } else if (!integer || lua_type(L, index) != LUA_TNUMBER || !std::isfinite(lua_tonumber(L, index))
               || std::fabs(lua_tonumber(L, index)) > 4.0e18 || std::trunc(lua_tonumber(L, index)) != lua_tonumber(L, index)) {
        luaL_error(L, "%s requires a stable key", name);
    }
    return keyValue(L, index, instance);
}

bool recipeBool(lua_State *L, const char *name, bool fallback) {
    lua_rawgetfield(L, -1, name);
    if (lua_isnil(L, -1)) { lua_pop(L, 1); return fallback; }
    if (lua_type(L, -1) != LUA_TBOOLEAN) { luaL_error(L, "%s must be a boolean", name); }
    bool value = lua_toboolean(L, -1);
    lua_pop(L, 1);
    return value;
}

std::array<float, 2> recipeSpring(lua_State *L, const char *name, omni_instance *instance) {
    lua_rawgetfield(L, -1, name);
    if (!lua_istable(L, -1)) { luaL_error(L, "%s must be a spring table", name); }
    recipeFields(L, lua_gettop(L), {"response", "bounce"}, name, instance);
    lua_rawgetfield(L, -1, "response");
    float response = inputNumber(L, -1, "spring response", 0.05, 2.5);
    lua_pop(L, 1);
    float bounce = inputField(L, "bounce", 0, 0, 0.95);
    lua_pop(L, 1);
    return {response, bounce};
}

void recipeValues(lua_State *L, std::string &recipe, char separator, std::initializer_list<float> values) {
    for (float value : values) { recipe += separator; appendNumber(L, recipe, value); }
}

uint32_t readRevealRecipe(lua_State *L, omni_instance *instance, bool shape) {
    const char *name = shape ? "shape reveal" : "reveal";
    if (!lua_istable(L, -1)) { luaL_error(L, "%s must be a spring table", name); }
    if (shape) {
        recipeFields(L, lua_gettop(L), {"response", "bounce", "delay", "hold", "exit"}, name, instance);
    } else {
        recipeFields(L, lua_gettop(L), {"response", "bounce", "delay", "hold"}, name, instance);
    }
    lua_rawgetfield(L, -1, "response");
    float response = inputNumber(L, -1, "spring response", 0.05, 2.5);
    lua_pop(L, 1);
    float bounce = inputField(L, "bounce", 0, 0, 0.95);
    float delay = inputField(L, "delay", 0, 0, 2);
    float hold = inputField(L, "hold", 0, 0, 2);
    bool exits = recipeBool(L, "exit", true);
    std::string recipe = "reveal";
    recipeValues(L, recipe, ':', {response, bounce});
    if (delay != 0 || hold != 0 || !exits) {
        recipe += "|shape";
        recipeValues(L, recipe, ':', {delay, hold, exits ? 1.0f : 0.0f});
    }
    if (recipe.size() > 256) { luaL_error(L, "reveal recipe exceeds its size limit"); }
    return internString(L, recipe.data(), recipe.size(), instance);
}

void readMorphImpulses(lua_State *L, std::string &recipe, omni_instance *instance) {
    lua_rawgetfield(L, -1, "impulses");
    if (!lua_isnil(L, -1)) {
        int count = recipeList(L, lua_gettop(L), 1, 8, "morph.impulses", instance);
        recipe += "|impulses:";
        std::string phases;
        bool scoped = false;
        for (int index = 1; index <= count; index++) {
            lua_rawgeti(L, -1, index);
            if (!lua_istable(L, -1)) { luaL_error(L, "morph impulse must be a table"); }
            recipeFields(L, lua_gettop(L), {"at", "after", "rising", "spring", "velocity", "w", "h", "pivot", "on"}, "morph impulse", instance);
            lua_rawgetfield(L, -1, "at");
            bool at = !lua_isnil(L, -1);
            lua_pop(L, 1);
            lua_rawgetfield(L, -1, "after");
            bool after = !lua_isnil(L, -1);
            lua_pop(L, 1);
            if (at == after) { luaL_error(L, "morph impulse requires exactly one of at and after"); }
            float time = inputField(L, at ? "at" : "after", 0, at ? -0.5 : 0, at ? 1.5 : maximumDuration);
            auto spring = recipeSpring(L, "spring", instance);
            bool rising = recipeBool(L, "rising", true);
            const Name pivots[] = {{"anchor", 6}, {"centre", 6}};
            lua_rawgetfield(L, -1, "pivot");
            unsigned pivot = lua_isnil(L, -1) ? 0 : inputEnum(L, "morph impulse pivot", pivots, 2);
            lua_pop(L, 1);
            const Name directions[] = {{"open", 4}, {"close", 5}};
            lua_rawgetfield(L, -1, "on");
            unsigned phase = lua_isnil(L, -1) ? 0 : inputEnum(L, "morph impulse on", directions, 2) + 1;
            lua_pop(L, 1);
            scoped = scoped || phase != 0;
            if (index > 1) { recipe += ';'; phases += ':'; }
            phases += static_cast<char>('0' + phase);
            appendNumber(L, recipe, at ? 0 : 1);
            recipeValues(L, recipe, ',', {time, rising ? 1.0f : 0.0f, spring[0], spring[1],
                inputField(L, "velocity", 0, -maximumExtent, maximumExtent),
                inputField(L, "w", 0, -maximumExtent, maximumExtent),
                inputField(L, "h", 0, -maximumExtent, maximumExtent), static_cast<float>(pivot)});
            lua_pop(L, 1);
        }
        if (scoped) { recipe += "|impulsePhases:" + phases; }
    }
    lua_pop(L, 1);
}

void readMorphAdhesion(lua_State *L, std::string &recipe, unsigned sourceEdge, omni_instance *instance) {
    lua_rawgetfield(L, -1, "adhere");
    if (!lua_isnil(L, -1)) {
        if (!lua_istable(L, -1)) { luaL_error(L, "morph.source.adhere must be a table"); }
        recipeFields(L, lua_gettop(L), {"left", "right", "top", "bottom"}, "morph.source.adhere", instance);
        const char *fields[] = {"top", "left", "right", "bottom"};
        std::array<float, 8> values{};
        bool any = false;
        for (unsigned index = 0; index < 4; index++) {
            lua_rawgetfield(L, -1, fields[index]);
            bool present = !lua_isnil(L, -1);
            if (present) {
                if (index == sourceEdge) { luaL_error(L, "morph.source.adhere must name sides other than the source edge"); }
                values[2 * index] = 1;
                values[2 * index + 1] = inputNumber(L, -1, "morph.source.adhere side", -maximumExtent, maximumExtent);
                any = true;
            }
            lua_pop(L, 1);
        }
        if (any) {
            recipe += "|adhere";
            for (float value : values) { recipeValues(L, recipe, ':', {value}); }
        }
    }
    lua_pop(L, 1);
}

void readMorphBindings(lua_State *L, std::string &recipe, omni_instance *instance) {
    lua_rawgetfield(L, -1, "source");
    const bool sourced = !lua_isnil(L, -1);
    if (sourced) {
        if (!lua_istable(L, -1)) { luaL_error(L, "morph.source must be a table"); }
        recipeFields(L, lua_gettop(L), {"target", "edge", "from", "span", "pads", "adhere", "contact"}, "morph.source", instance);
        lua_rawgetfield(L, -1, "target");
        uint64_t target = recipeKey(L, -1, "morph.source.target", instance);
        lua_pop(L, 1);
        const Name edges[] = {{"top", 3}, {"left", 4}, {"right", 5}, {"bottom", 6}};
        lua_rawgetfield(L, -1, "edge");
        unsigned edge = inputEnum(L, "morph.source.edge", edges, 4);
        lua_pop(L, 1);
        float from = inputField(L, "from", 0, -maximumExtent, maximumExtent);
        float span = inputField(L, "span", 0, 0, maximumExtent);
        if (span <= 0) { luaL_error(L, "morph.source.span must be positive"); }
        float pads[4]{};
        lua_rawgetfield(L, -1, "pads");
        bool hasPads = !lua_isnil(L, -1);
        if (hasPads) {
            if (!lua_istable(L, -1)) { luaL_error(L, "morph.source.pads must be a table"); }
            recipeFields(L, lua_gettop(L), {"left", "right", "top", "bottom"}, "morph.source.pads", instance);
            int index = 0;
            for (const char *field : {"left", "right", "top", "bottom"}) {
                pads[index++] = inputField(L, field, 0, -maximumExtent, maximumExtent);
            }
        }
        lua_pop(L, 1);
        bool contact = recipeBool(L, "contact", false);
        if (contact && hasPads) { luaL_error(L, "morph.source.contact cannot be combined with pads"); }
        if (contact) { recipe += "|sourceContact:1"; }
        recipe += "|source:";
        appendNumber(L, recipe, target);
        recipeValues(L, recipe, ':', {static_cast<float>(edge), from, span, hasPads ? 1.0f : 0.0f, pads[0], pads[1], pads[2], pads[3]});
        readMorphAdhesion(L, recipe, edge, instance);
    }
    lua_pop(L, 1);
    lua_rawgetfield(L, -1, "trigger");
    if (!lua_isnil(L, -1)) {
        if (!lua_istable(L, -1)) { luaL_error(L, "morph.trigger must be a table"); }
        recipeFields(L, lua_gettop(L), {"shape", "at", "rising", "contact", "beat"}, "morph.trigger", instance);
        if (recipeBool(L, "beat", false)) {
            for (const char *field : {"shape", "at", "rising", "contact"}) {
                lua_rawgetfield(L, -1, field);
                if (!lua_isnil(L, -1)) { luaL_error(L, "morph.trigger.beat cannot be combined with %s", field); }
                lua_pop(L, 1);
            }
            if (sourced) { luaL_error(L, "morph.source cannot be combined with morph.trigger"); }
            recipe += "|beat:1";
            lua_pop(L, 1);
            return;
        }
        lua_rawgetfield(L, -1, "shape");
        uint64_t shape = recipeKey(L, -1, "morph.trigger.shape", instance);
        lua_pop(L, 1);
        lua_rawgetfield(L, -1, "at");
        float at = inputNumber(L, -1, "morph.trigger.at", -0.5, 1.5);
        lua_pop(L, 1);
        if (recipeBool(L, "contact", false)) { recipe += "|triggerContact:1"; }
        recipe += "|trigger:";
        appendNumber(L, recipe, shape);
        recipeValues(L, recipe, ':', {at, recipeBool(L, "rising", true) ? 1.0f : 0.0f});
    }
    lua_pop(L, 1);
}

uint32_t readMorph(lua_State *L, bool shape, bool frame, omni_instance *instance) {
    if (!lua_istable(L, -1)) { luaL_error(L, "morph must be a table"); }
    luaL_checkstack(L, 8, "morph recipe");
    recipeFields(L, lua_gettop(L), shape ? std::initializer_list<const char *>{"anchor", "stops", "stretch", "impulses", "edges", "source", "trigger"}
                                            : std::initializer_list<const char *>{"anchor", "stops", "stretch", "track"}, "morph", instance);
    lua_rawgetfield(L, -1, "track");
    bool tracked = !lua_isnil(L, -1);
    uint64_t track = tracked ? recipeKey(L, -1, "morph.track", instance) : 0;
    lua_pop(L, 1);
    if (tracked) {
        recipeFields(L, lua_gettop(L), {"track"}, "path track morph", instance);
        std::string recipe = "morph:0.5:0.5:0:0:0:0:0,1,1,1,1,1;1,1,1,1,1,1|track:";
        appendNumber(L, recipe, track);
        return internString(L, recipe.data(), recipe.size(), instance);
    }
    float anchor[2] = {0.5, 0.5};
    recipeAnchor(L, anchor, instance);
    float stretch[4]{};
    lua_rawgetfield(L, -1, "stretch");
    if (!lua_isnil(L, -1)) {
        if (!shape) { luaL_error(L, "stretch is only supported on ui.shape morphs"); }
        if (!lua_istable(L, -1)) { luaL_error(L, "morph.stretch must be a table"); }
        recipeFields(L, lua_gettop(L), {"gain", "max", "w", "h"}, "morph.stretch", instance);
        int index = 0;
        for (const char *field : {"gain", "max", "w", "h"}) {
            stretch[index] = inputField(L, field, 0, index < 2 ? 0 : -maximumExtent, maximumExtent);
            index++;
        }
    }
    lua_pop(L, 1);
    std::string recipe = "morph";
    recipe.reserve(1536);
    recipeValues(L, recipe, ':', {anchor[0], anchor[1], stretch[0], stretch[1], stretch[2], stretch[3]});
    recipe += ':';
    lua_rawgetfield(L, -1, "edges");
    bool edges = !lua_isnil(L, -1);
    lua_pop(L, 1);
    lua_rawgetfield(L, -1, "stops");
    if (edges && !lua_isnil(L, -1)) { luaL_error(L, "morph.edges cannot be combined with stops"); }
    std::string offsets;
    bool hasOffsets = false;
    if (!edges) {
        int table = lua_gettop(L);
        int count = recipeList(L, table, 2, 16, "morph.stops", instance);
        float previous = -1;
        for (int index = 1; index <= count; index++) {
            lua_rawgeti(L, table, index);
            if (!lua_istable(L, -1)) { luaL_error(L, "each morph stop must be a table"); }
            recipeFields(L, lua_gettop(L), frame ? std::initializer_list<const char *>{"at", "scale", "w", "h", "round", "thickness", "dx", "dy"}
                : shape ? std::initializer_list<const char *>{"at", "scale", "w", "h", "round", "dx", "dy"}
                        : std::initializer_list<const char *>{"at", "scale", "opacity", "dx", "dy"}, "morph stop", instance);
            lua_rawgetfield(L, -1, "at");
            float at = inputNumber(L, -1, "morph stop at", -0.5, 1.5);
            lua_pop(L, 1);
            if (at <= previous) { luaL_error(L, "morph stop at values must be strictly increasing"); }
            previous = at;
            if (index > 1) { recipe += ';'; offsets += ';'; }
            appendNumber(L, recipe, at);
            for (const char *field : {"scale", "opacity", "w", "h", "round"}) {
                bool unit = std::strcmp(field, "opacity") == 0 || std::strcmp(field, "round") == 0;
                recipe += ',';
                appendNumber(L, recipe, inputField(L, field, 1, 0, unit ? 1 : maximumExtent));
            }
            float dx = inputField(L, "dx", 0, -maximumExtent, maximumExtent);
            float dy = inputField(L, "dy", 0, -maximumExtent, maximumExtent);
            float thickness = inputField(L, "thickness", 1, 0, maximumExtent);
            hasOffsets = hasOffsets || dx != 0 || dy != 0 || thickness != 1;
            appendNumber(L, offsets, dx);
            recipeValues(L, offsets, ',', {dy, thickness});
            lua_pop(L, 1);
        }
    } else {
        recipe += "0,1,1,1,1,1;1,1,1,1,1,1";
    }
    lua_pop(L, 1);
    if (hasOffsets) { recipe += "|offsets:"; recipe += offsets; }
    if (edges) {
        if (!shape) { luaL_error(L, "morph.edges requires ui.shape"); }
        lua_rawgetfield(L, -1, "edges");
        if (!lua_istable(L, -1)) { luaL_error(L, "morph.edges must be a table"); }
        recipeFields(L, lua_gettop(L), {"lead", "trail", "thin", "unit"}, "morph.edges", instance);
        auto lead = recipeSpring(L, "lead", instance);
        auto trail = recipeSpring(L, "trail", instance);
        float thin = inputField(L, "thin", 0, 0, 1);
        float unit = inputField(L, "unit", 0, 0, maximumExtent);
        if (unit <= 0) { luaL_error(L, "morph.edges.unit must be positive"); }
        recipe += "|edges";
        recipeValues(L, recipe, ':', {lead[0], lead[1], trail[0], trail[1], thin, unit});
        lua_pop(L, 1);
    }
    readMorphImpulses(L, recipe, instance);
    readMorphBindings(L, recipe, instance);
    if (recipe.size() > 1536) { luaL_error(L, "morph recipe exceeds its size limit"); }
    return internString(L, recipe.data(), recipe.size(), instance);
}

uint32_t readPulse(lua_State *L, omni_instance *instance) {
    if (!lua_istable(L, -1)) { luaL_error(L, "pulse must be a table"); }
    luaL_checkstack(L, 5, "pulse");
    recipeFields(L, lua_gettop(L), {"key", "duration", "rotate", "scale", "dx", "dy"}, "pulse", instance);
    lua_rawgetfield(L, -1, "key");
    uint64_t key = recipeKey(L, -1, "pulse.key", instance, true);
    lua_pop(L, 1);
    float duration = inputField(L, "duration", 0, 0, maximumDuration);
    if (duration <= 0) { luaL_error(L, "pulse.duration must be positive"); }
    std::string recipe = "pulse:";
    appendNumber(L, recipe, key);
    recipeValues(L, recipe, ':', {duration});
    unsigned channels = 0;
    for (const char *field : {"rotate", "scale", "dx", "dy"}) {
        recipe += ':';
        lua_rawgetfield(L, -1, field);
        if (!lua_isnil(L, -1)) {
            channels++;
            int table = lua_gettop(L);
            int count = recipeList(L, table, 2, 256, "pulse channel", instance);
            float previous = 0;
            for (int index = 1; index <= count; index++) {
                lua_rawgeti(L, table, index);
                float value = inputNumber(L, -1, "pulse sample", -maximumExtent, maximumExtent);
                if (index > 1 && std::strcmp(field, "rotate") == 0 && std::fabs(value - previous) >= 180) {
                    luaL_error(L, "adjacent pulse.rotate samples must differ by less than 180 degrees; add intermediate samples");
                }
                if (index == count && value != 0) { luaL_error(L, "pulse.%s must end at zero", field); }
                if (index > 1) { recipe += ','; }
                appendNumber(L, recipe, value);
                previous = value;
                lua_pop(L, 1);
            }
        }
        lua_pop(L, 1);
    }
    if (channels == 0) { luaL_error(L, "pulse requires at least one channel"); }
    if (recipe.size() > 16384) { luaL_error(L, "pulse recipe exceeds its size limit"); }
    return internString(L, recipe.data(), recipe.size(), instance);
}

uint32_t readPresence(lua_State *L, omni_instance *instance, FieldCheck &check) {
    if (!lua_istable(L, -1)) { luaL_error(L, "appear and exit must be tables"); }
    luaL_checkstack(L, 4, "lifecycle motion");
    std::string recipe = "life";
    recipe.reserve(128);
    for (const char *field : {"opacity", "scale", "dx", "dy"}) {
        bool opacity = std::strcmp(field, "opacity") == 0;
        bool scale = std::strcmp(field, "scale") == 0;
        float value = inputField(L, field, opacity || scale ? 1 : 0,
            opacity || scale ? 0 : -maximumExtent, opacity ? 1 : maximumExtent);
        recipe += ':';
        appendNumber(L, recipe, value);
    }
    float anchor[2] = {0.5, 0.5};
    recipeAnchor(L, anchor, instance);
    for (float value : {anchor[0], anchor[1], inputField(L, "delay", 0, 0, 2)}) {
        recipe += ':';
        appendNumber(L, recipe, value);
    }
    lua_rawgetfield(L, -1, "animate");
    if (lua_isnil(L, -1)) {
        recipe += ":inherit";
    } else {
        omni_wire_node animation{};
        FieldCheck motion;
        readAnimate(L, animation, instance, motion);
        if (!motion.wrong.empty()) { check.reject(L, -1, "animate"); }
        recipe += ':';
        appendNumber(L, recipe, static_cast<unsigned>(animation.motion));
        recipe += ':';
        appendNumber(L, recipe, static_cast<unsigned>(animation.motion_curve));
        recipe += ':';
        if (animation.motion_curve_ref != 0) {
            const InternTable &strings = instance->vm->package.strings;
            uint32_t ref = animation.motion_curve_ref;
            recipe.append(strings.arena.data() + strings.offsets[ref], strings.lengths[ref]);
        }
    }
    lua_pop(L, 1);
    if (recipe.size() > 1536) { luaL_error(L, "lifecycle recipe exceeds its size limit"); }
    return internString(L, recipe.data(), recipe.size(), instance);
}

void readManipulationSize(lua_State *L, const char *name, float &width, float &height) {
    lua_rawgetfield(L, -1, name);
    if (!lua_istable(L, -1)) { luaL_error(L, "gesture.track.%s must contain w and h", name); }
    width = inputField(L, "w", 0, 0, maximumExtent);
    height = inputField(L, "h", 0, 0, maximumExtent);
    if (width <= 0 || height <= 0) { luaL_error(L, "gesture.track.%s sizes must be positive", name); }
    lua_pop(L, 1);
}

void readManipulation(lua_State *L, omni_wire_node &node, omni_instance *instance, uint8_t mode) {
    luaL_checkstack(L, 4, "manipulation tracking");
    if (node.gesture_source != 0 || (node.gesture_axis != 3 && node.gesture_axis != 4)) {
        luaL_error(L, "manipulation tracking requires pointer source and free axis");
    }
    node.gesture_axis = 3;
    lua_rawgetfield(L, -1, "target");
    int type = lua_type(L, -1);
    size_t length = 0;
    if (type == LUA_TSTRING) {
        lua_tolstring(L, -1, &length);
        if (length == 0 || length > 256) { luaL_error(L, "gesture.track.target must contain 1 to 256 bytes"); }
    } else if (type != LUA_TNUMBER || !std::isfinite(lua_tonumber(L, -1))
               || std::fabs(lua_tonumber(L, -1)) > 4.0e18 || std::trunc(lua_tonumber(L, -1)) != lua_tonumber(L, -1)) {
        luaL_error(L, "gesture.track.target must be a stable string or integer key");
    }
    uint64_t target = keyValue(L, -1, instance);
    lua_pop(L, 1);
    float values[8]{};
    lua_rawgetfield(L, -1, "bounds");
    if (!lua_istable(L, -1)) { luaL_error(L, "gesture.track.bounds must contain x, y, w and h"); }
    values[0] = inputField(L, "x", 0, -maximumExtent, maximumExtent);
    values[1] = inputField(L, "y", 0, -maximumExtent, maximumExtent);
    values[2] = inputField(L, "w", 0, 0, maximumExtent);
    values[3] = inputField(L, "h", 0, 0, maximumExtent);
    lua_pop(L, 1);
    if (values[2] <= 0 || values[3] <= 0) { luaL_error(L, "gesture.track.bounds sizes must be positive"); }
    readManipulationSize(L, "min", values[4], values[5]);
    readManipulationSize(L, "max", values[6], values[7]);
    if (values[4] > values[6] || values[5] > values[7] || values[6] > values[2] || values[7] > values[3]) {
        luaL_error(L, "gesture.track sizes require min <= max <= bounds");
    }
    lua_rawgetfield(L, -1, "edge");
    uint8_t resize = 0;
    if (mode == 1 || mode == 2) {
        const Name names[] = {{"w", 1}, {"e", 1}, {"n", 1}, {"s", 1}, {"nw", 2}, {"ne", 2}, {"sw", 2}, {"se", 2}};
        const uint8_t masks[] = {1, 2, 4, 8, 5, 6, 9, 10};
        resize = masks[inputEnum(L, "gesture.track.edge", names, 8)];
        if (mode == 2 && resize != 5 && resize != 6 && resize != 9 && resize != 10) {
            luaL_error(L, "scale requires a corner edge");
        }
    } else if (!lua_isnil(L, -1)) {
        luaL_error(L, "move tracking cannot declare a resize edge");
    }
    lua_pop(L, 1);
    float inset[2]{};
    lua_rawgetfield(L, -1, "inset");
    if (!lua_isnil(L, -1)) {
        if (mode == 1) { luaL_error(L, "inset requires move or scale"); }
        if (!lua_istable(L, -1)) { luaL_error(L, "gesture.track.inset must contain x and y"); }
        recipeFields(L, lua_gettop(L), {"x", "y"}, "gesture.track.inset", instance);
        for (int index = 0; index < 2; index++) {
            lua_rawgetfield(L, -1, index == 0 ? "x" : "y");
            inset[index] = inputNumber(L, -1, "gesture.track.inset", 0, 0.5);
            lua_pop(L, 1);
            if (inset[index] >= 0.5) { luaL_error(L, "gesture.track.inset must be less than 0.5"); }
        }
    }
    lua_pop(L, 1);
    std::string recipe = mode == 0 ? "manip:move:" : mode == 1 ? "manip:resize:" : "manip:scale:";
    recipe.reserve(512);
    appendNumber(L, recipe, target);
    for (float value : values) {
        recipe += ':';
        appendNumber(L, recipe, value);
    }
    recipe += ':';
    appendNumber(L, recipe, static_cast<unsigned>(resize));
    for (float value : inset) {
        recipe += ':';
        appendNumber(L, recipe, value);
    }
    lua_rawgetfield(L, -1, "outline");
    if (!lua_isnil(L, -1)) {
        uint32_t packed = 0;
        uint16_t role = 0;
        bool enabled = lua_type(L, -1) != LUA_TBOOLEAN;
        if (!enabled && lua_toboolean(L, -1)) { luaL_error(L, "outline must be false or a colour"); }
        if (enabled) {
            if (lua_type(L, -1) != LUA_TSTRING && lua_type(L, -1) != LUA_TNUMBER) { luaL_error(L, "outline must be false or a colour"); }
            colorValue(L, packed, role);
        }
        recipe += "|outline:";
        appendNumber(L, recipe, enabled ? 1 : 0);
        recipe += ':';
        appendNumber(L, recipe, packed);
        recipe += ':';
        appendNumber(L, recipe, role);
    }
    lua_pop(L, 1);
    if (recipe.size() > 512) { luaL_error(L, "manipulation recipe exceeds its size limit"); }
    node.gesture_track = internString(L, recipe.data(), recipe.size(), instance);
}

uint32_t readEffect(lua_State *L, omni_instance *instance) {
    luaL_checkstack(L, 3, "effect");
    if (!lua_istable(L, -1)) { luaL_error(L, "effect must be a table"); }
    lua_rawgetfield(L, -1, "fps");
    float fps = lua_isnil(L, -1) ? 30 : inputNumber(L, -1, "effect.fps", 0, 120);
    if (!lua_isnil(L, -1) && lua_tonumber(L, -1) != std::trunc(lua_tonumber(L, -1))) {
        luaL_error(L, "effect.fps must be an integer");
    }
    lua_pop(L, 1);
    float bleed = inputField(L, "bleed", 0, 0, 128);
    float values[4]{};
    lua_rawgetfield(L, -1, "values");
    if (!lua_isnil(L, -1)) {
        if (!lua_istable(L, -1) || lua_objlen(L, -1) > 4) { luaL_error(L, "effect.values must contain up to four numbers"); }
        int table = lua_gettop(L);
        int count = lua_objlen(L, table);
        int entries = 0;
        int iterator = 0;
        while ((iterator = lua_rawiter(L, table, iterator)) >= 0) {
            countSteps(L, instance, 1);
            double key = lua_tonumber(L, -2);
            if (lua_type(L, -2) != LUA_TNUMBER || key < 1 || key > count || key != std::trunc(key)) {
                luaL_error(L, "effect.values must be a dense list");
            }
            values[static_cast<int>(key) - 1] = inputNumber(L, -1, "effect.values", -maximumExtent, maximumExtent);
            entries++;
            lua_pop(L, 2);
        }
        if (entries != count) { luaL_error(L, "effect.values must be a dense list"); }
    }
    lua_pop(L, 1);
    lua_rawgetfield(L, -1, "source");
    size_t length = 0;
    const char *source = lua_type(L, -1) == LUA_TSTRING ? lua_tolstring(L, -1, &length) : nullptr;
    bool asset = source != nullptr && length >= 12 && std::memcmp(source, "@omni-asset:", 12) == 0;
    if (source == nullptr || length == 0 || length > 240 || (!asset && std::memchr(source, '/', length) != nullptr)
        || (length == 1 && source[0] == '.') || (length == 2 && source[0] == '.' && source[1] == '.')) {
        luaL_error(L, "effect.source must be a shader file name or asset reference of at most 240 bytes");
    }
    for (size_t index = 0; index < length; index++) {
        unsigned char byte = static_cast<unsigned char>(source[index]);
        if (byte < 32 || byte == 127) { luaL_error(L, "effect.source cannot contain control characters"); }
    }
    std::string recipe = "effect:";
    recipe.reserve(512);
    appendNumber(L, recipe, fps);
    recipe += ':';
    appendNumber(L, recipe, bleed);
    for (float value : values) {
        recipe += ':';
        appendNumber(L, recipe, value);
    }
    recipe += ':';
    recipe.append(source, length);
    lua_pop(L, 1);
    return internString(L, recipe.data(), recipe.size(), instance);
}

void readTrack(lua_State *L, omni_wire_node &node, omni_instance *instance) {
    luaL_checkstack(L, 3, "gesture track");
    lua_rawgetfield(L, -1, "track");
    if (lua_isnil(L, -1)) { lua_pop(L, 1); return; }
    if (!lua_istable(L, -1)) { luaL_error(L, "gesture.track must be a table"); }
    lua_rawgetfield(L, -1, "mode");
    if (!lua_isnil(L, -1)) {
        const Name modes[] = {{"move", 4}, {"resize", 6}, {"scale", 5}};
        uint8_t mode = inputEnum(L, "gesture.track.mode", modes, 3);
        lua_pop(L, 1);
        readManipulation(L, node, instance, mode);
        lua_pop(L, 1);
        return;
    }
    lua_pop(L, 1);
    lua_rawgetfield(L, -1, "outline");
    if (!lua_isnil(L, -1)) { luaL_error(L, "outline requires a manipulation mode"); }
    lua_pop(L, 1);
    if (node.gesture_commit_distance <= 0) { luaL_error(L, "gesture.track requires a positive commit.distance"); }
    const char *channels[] = {"dx", "dy", "scale", "opacity"};
    float values[12] = {0, 0, 0, 0, 0, 0, 1, 1, 0, 1, 1, 0};
    unsigned mask = 0;
    for (unsigned channel = 0; channel < 4; channel++) {
        lua_rawgetfield(L, -1, channels[channel]);
        if (!lua_isnil(L, -1)) {
            if (!lua_istable(L, -1) || lua_objlen(L, -1) != 2) {
                luaL_error(L, "gesture.track.%s must contain from and to values", channels[channel]);
            }
            for (int index = 0; index < 2; index++) {
                lua_rawgeti(L, -1, index + 1);
                values[channel * 3 + index] = inputNumber(L, -1, channels[channel],
                    channel < 2 ? -maximumExtent : 0, channel == 3 ? 1 : maximumExtent);
                lua_pop(L, 1);
            }
            values[channel * 3 + 2] = inputField(L, "rubber", 0, 0, 1);
            mask |= 1u << channel;
        }
        lua_pop(L, 1);
    }
    if (mask == 0) { luaL_error(L, "gesture.track requires at least one channel"); }
    std::string recipe = "track:";
    recipe.reserve(384);
    appendNumber(L, recipe, mask);
    for (float value : values) {
        recipe += ':';
        appendNumber(L, recipe, value);
    }
    if (recipe.size() > 384) { luaL_error(L, "tracking recipe exceeds its size limit"); }
    node.gesture_track = internString(L, recipe.data(), recipe.size(), instance);
    lua_pop(L, 1);
}

void readGesture(lua_State *L, omni_wire_node &node, omni_instance *instance) {
    if (!lua_istable(L, -1)) { luaL_error(L, "gesture must be a table"); }
    const Name axes[] = {{"none", 4}, {"x", 1}, {"y", 1}, {"free", 4}, {"auto", 4}};
    const Name sources[] = {{"pointer", 7}, {"scroll", 6}, {"both", 4}};
    const Name directions[] = {{"any", 3}, {"left", 4}, {"right", 5}, {"up", 2}, {"down", 4}};
    lua_rawgetfield(L, -1, "axis");
    node.gesture_axis = lua_isnil(L, -1) ? 4 : inputEnum(L, "gesture.axis", axes, 5);
    lua_pop(L, 1);
    lua_rawgetfield(L, -1, "source");
    node.gesture_source = lua_isnil(L, -1) ? 0 : inputEnum(L, "gesture.source", sources, 3);
    lua_pop(L, 1);
    node.gesture_threshold = inputField(L, "threshold", 4, 0, maximumExtent);
    node.gesture_lock_distance = inputField(L, "lockDistance", 1, 0, maximumExtent);
    node.gesture_dominance = inputField(L, "dominance", 1.25f, 1, maximumExtent);
    lua_rawgetfield(L, -1, "commit");
    if (!lua_isnil(L, -1)) {
        if (!lua_istable(L, -1)) { luaL_error(L, "gesture.commit must be a table"); }
        node.gesture_commit_distance = inputField(L, "distance", 0, 0, maximumExtent);
        node.gesture_commit_velocity = inputField(L, "velocity", 0, 0, maximumExtent);
        lua_rawgetfield(L, -1, "direction");
        node.gesture_direction = lua_isnil(L, -1) ? 0 : inputEnum(L, "gesture.commit.direction", directions, 5);
        lua_pop(L, 1);
    }
    lua_pop(L, 1);
    readTrack(L, node, instance);
}

void readKeys(lua_State *L, omni_wire_node &node, omni_instance *instance) {
    if (!lua_istable(L, -1)) { luaL_error(L, "keys must be a list of names"); }
    int table = lua_gettop(L);
    int length = lua_objlen(L, table);
    if (length > 64) { luaL_error(L, "keys may declare at most 64 names"); }
    std::vector<std::string> names;
    names.reserve(static_cast<size_t>(length));
    int iterator = 0;
    while ((iterator = lua_rawiter(L, table, iterator)) >= 0) {
        countSteps(L, instance, 1);
        double key = lua_tonumber(L, -2);
        if (lua_type(L, -2) != LUA_TNUMBER || key < 1 || key > length || key != std::trunc(key)) {
            luaL_error(L, "keys must be a dense list of names");
        }
        size_t size = 0;
        const char *value = lua_type(L, -1) == LUA_TSTRING ? lua_tolstring(L, -1, &size) : nullptr;
        if (value == nullptr || size == 0 || size > 32) { luaL_error(L, "key names must contain 1 to 32 bytes"); }
        std::string name(value, size);
        for (char &character : name) {
            unsigned char byte = static_cast<unsigned char>(character);
            if (byte < 32 || byte == 127) { luaL_error(L, "key names cannot contain control characters"); }
            if (character >= 'A' && character <= 'Z') { character = static_cast<char>(character + ('a' - 'A')); }
        }
        names.push_back(std::move(name));
        lua_pop(L, 2);
    }
    if (names.size() != static_cast<size_t>(length)) { luaL_error(L, "keys must be a dense list of names"); }
    std::sort(names.begin(), names.end());
    names.erase(std::unique(names.begin(), names.end()), names.end());
    std::string joined;
    for (const std::string &name : names) {
        if (!joined.empty()) { joined += '\n'; }
        joined += name;
    }
    node.keys = joined.empty() ? 0 : internString(L, joined.data(), joined.size(), instance);
}

double countValue(lua_State *L, FieldCheck &check, double maximum) {
    int valid = 0;
    double value = lua_tonumberx(L, -1, &valid);
    if (valid != 0 && value >= 0) {
        return std::min(value, maximum);
    }
    check.reject(L, -1);
    return 0;
}

void colorField(lua_State *L, FieldCheck &check, uint32_t &packed, uint16_t &role) {
    colorValue(L, packed, role);
    if (packed == 0 && role == 0 && lua_type(L, -1) != LUA_TSTRING && lua_type(L, -1) != LUA_TNUMBER) {
        check.reject(L, -1);
    }
}

uint32_t textField(lua_State *L, omni_instance *instance, FieldCheck &check) {
    uint32_t id = internValue(L, -1, instance);
    if (id == 0) { check.reject(L, -1); }
    return id;
}

uint32_t actionField(lua_State *L, omni_instance *instance, FieldCheck &check) {
    uint32_t action = actionValue(L, instance);
    if (action == 0) { check.reject(L, -1); }
    return action;
}

bool flagValue(lua_State *L, FieldCheck &check) {
    if (lua_type(L, -1) != LUA_TBOOLEAN) { check.reject(L, -1); }
    return lua_toboolean(L, -1);
}

void readPadding(lua_State *L, omni_wire_node &node, omni_instance *instance, FieldCheck &check) {
    if (!lua_istable(L, -1)) {
        std::fill_n(node.padding, 4, floatValue(L, -1, check));
        return;
    }
    luaL_checkstack(L, 4, "pad");
    recipeFields(L, lua_gettop(L), {"x", "y", "left", "right", "top", "bottom"}, "pad", instance);
    const float x = inputField(L, "x", 0, -maximumExtent, maximumExtent);
    const float y = inputField(L, "y", 0, -maximumExtent, maximumExtent);
    node.padding[0] = inputField(L, "left", x, -maximumExtent, maximumExtent);
    node.padding[1] = inputField(L, "top", y, -maximumExtent, maximumExtent);
    node.padding[2] = inputField(L, "right", x, -maximumExtent, maximumExtent);
    node.padding[3] = inputField(L, "bottom", y, -maximumExtent, maximumExtent);
}

void readField(lua_State *L, int atom, omni_wire_node &node, omni_instance *instance, FieldCheck &check) {
    switch (atom) {
    case AtomKind: node.kind = static_cast<uint8_t>(unsignedValue(L, -1, 255)); break;
    case AtomKey:
        node.key = keyValue(L, -1, instance);
        if (node.key == 0) { check.reject(L, -1); }
        break;
    case AtomAxis: node.axis = enumValue(L, -1, axisNames, 3, check); break;
    case AtomWidth: node.width = floatValue(L, -1, check); break;
    case AtomHeight: node.height = floatValue(L, -1, check); break;
    case AtomGrow: node.grow = std::fmax(0.0f, floatValue(L, -1, check)); break;
    case AtomGap: node.gap = floatValue(L, -1, check); break;
    case AtomPadding: readPadding(L, node, instance, check); break;
    case AtomCenter: node.center_cross = flagValue(L, check) ? 1 : 0; break;
    case AtomStretch:
        if (flagValue(L, check)) {
            node.behavior_flags |= OMNI_NODE_BEHAVIOR_STRETCH;
        }
        break;
    case AtomFill: colorField(L, check, node.fill, node.fill_role); break;
    case AtomBorder: colorField(L, check, node.stroke, node.stroke_role); break;
    case AtomBorderWidth: node.stroke_width = floatValue(L, -1, check); break;
    case AtomRadius: node.corner_radius = floatValue(L, -1, check); break;
    case AtomOpacity: node.opacity = floatValue(L, -1, check); break;
    case AtomText: node.text = textField(L, instance, check); break;
    case AtomReserve: node.reserve = textField(L, instance, check); break;
    case AtomStyle:
        node.style = static_cast<uint16_t>((node.style & ~OMNI_STYLE_BASE_MASK) | enumValue(L, -1, styleNames, styleCount, check));
        break;
    case AtomWeight:
        node.style = static_cast<uint16_t>(
            (node.style & ~OMNI_STYLE_WEIGHT_MASK) | ((enumValue(L, -1, weightNames, 9, check) + 1) << OMNI_STYLE_WEIGHT_SHIFT)
        );
        break;
    case AtomFont:
        node.style = static_cast<uint16_t>(
            (node.style & ~OMNI_STYLE_FONT_MASK) | (fontValue(L, -1, instance, check) << OMNI_STYLE_FONT_SHIFT)
        );
        break;
    case AtomFilled:
        node.style = static_cast<uint16_t>(
            flagValue(L, check) ? node.style | OMNI_STYLE_FILLED : node.style & ~OMNI_STYLE_FILLED
        );
        break;
    case AtomRotate: {
        node.rotate = floatValue(L, -1, check);
        double quarter = std::fmod(std::fabs(node.rotate), 180.0);
        node.style = static_cast<uint16_t>(
            quarter == 90.0 ? node.style | OMNI_STYLE_QUARTER : node.style & ~OMNI_STYLE_QUARTER
        );
        break;
    }
    case AtomLoop: readLoop(L, node, instance, check); break;
    case AtomTrail:
        node.options = static_cast<uint8_t>(
            flagValue(L, check) ? node.options | OMNI_NODE_OPTION_TRAIL : node.options & ~OMNI_NODE_OPTION_TRAIL
        );
        break;
    case AtomSize: node.text_size = static_cast<uint16_t>(std::lround(countValue(L, check, 655.35) * 100)); break;
    case AtomMaxWidth: node.max_width = std::fmax(0.0f, floatValue(L, -1, check)); break;
    case AtomLetterSpacing:
        node.letter_spacing = static_cast<int16_t>(std::lround(
            std::clamp(numberValue(L, -1, check), -maximumLetterSpacing, maximumLetterSpacing) * 100
        ));
        break;
    case AtomLineHeight: {
        double height = countValue(L, check, maximumLineHeight);
        node.line_height = height > 0 ? static_cast<uint16_t>(std::lround(std::fmax(height, minimumLineHeight) * 100)) : 0;
        break;
    }
    case AtomWindow:
        node.icon_ref = textField(L, instance, check);
        node.flags = static_cast<uint16_t>((node.flags & ~OMNI_NODE_ICON_MASK) | OMNI_NODE_ICON_WINDOW);
        break;
    case AtomPid:
        node.icon_ref = textField(L, instance, check);
        node.flags = static_cast<uint16_t>((node.flags & ~OMNI_NODE_ICON_MASK) | OMNI_NODE_ICON_PID);
        break;
    case AtomPlaceholder: node.placeholder = textField(L, instance, check); break;
    case AtomHoverScale: node.hover_scale = std::fmax(0.0f, floatValue(L, -1, check)); break;
    case AtomHoverOpacity: node.hover_opacity = std::fmin(1.0f, std::fmax(0.0f, floatValue(L, -1, check))); break;
    case AtomHelp: node.help = textField(L, instance, check); break;
    case AtomImage: {
        std::string recipe;
        if (resourceImage(L, -1, recipe)) {
            node.resource_image_ref = internString(L, recipe.data(), recipe.size(), instance);
        } else {
            node.text = textField(L, instance, check);
        }
        break;
    }
    case AtomTexture:
        if (lua_type(L, -1) != LUA_TSTRING) { luaL_error(L, "texture must be an image path"); }
        node.texture_ref = textField(L, instance, check);
        break;
    case AtomBlurRadius: node.blur_radius = inputNumber(L, -1, "blurRadius", 0, 64); break;
    case AtomSaturation: node.saturation = inputNumber(L, -1, "saturation", 0, 3); break;
    case AtomManipulationCommit: {
        size_t length = 0;
        const char *value = lua_type(L, -1) == LUA_TSTRING ? lua_tolstring(L, -1, &length) : nullptr;
        if (value == nullptr || length == 0 || length > 96) {
            luaL_error(L, "manipulationCommit must contain 1 to 96 bytes");
        }
        node.manipulation_commit = internString(L, value, length, instance);
        break;
    }
    case AtomDecorative:
        if (lua_type(L, -1) != LUA_TBOOLEAN) { luaL_error(L, "decorative must be a boolean"); }
        if (lua_toboolean(L, -1)) { node.behavior_flags |= OMNI_NODE_BEHAVIOR_DECORATIVE; }
        break;
    case AtomEffect: node.effect_ref = readEffect(L, instance); break;
    case AtomManipulationFollow: node.manipulation_follow = readSpringRecipe(L, "spring", instance); break;
    case AtomReveal: node.reveal = 1; break;
    case AtomPulse: node.pulse = readPulse(L, instance); break;
    case AtomShadowOffset: {
        if (!lua_istable(L, -1)) { luaL_error(L, "shadowOffset must contain x and y"); }
        recipeFields(L, lua_gettop(L), {"x", "y"}, "shadowOffset", instance);
        lua_rawgetfield(L, -1, "x");
        node.shadow_offset_x = inputNumber(L, -1, "shadowOffset.x", -256, 256);
        lua_pop(L, 1);
        lua_rawgetfield(L, -1, "y");
        node.shadow_offset_y = inputNumber(L, -1, "shadowOffset.y", -256, 256);
        lua_pop(L, 1);
        break;
    }
    case AtomBackdrop:
    case AtomRim:
    case AtomGradient: node.behavior_flags |= bodyRecipeFields; break;
    case AtomFollow:
    case AtomHit:
    case AtomFollowRadius: node.behavior_flags |= shapeRecipeFields; break;
    case AtomMorph: node.morph = 1; break;
    case AtomCursor: {
        const Name names[] = {{"grab", 4}, {"pointer", 7}};
        node.behavior_flags |= (static_cast<uint32_t>(inputEnum(L, "cursor", names, 2)) + 1) << 3;
        break;
    }
    case AtomThumbnail: node.thumbnail = inputNumber(L, -1, "thumbnail", 1, 2048); break;
    case AtomDragItems:
        if (!lua_isnil(L, -1)) {
            pushResourceDrag(L, lua_gettop(L));
            node.resource_drag_ref = actionValue(L, instance);
            lua_pop(L, 1);
        }
        break;
    case AtomOnDragOut: node.resource_drag_action = inputAction(L, instance, "onDragOut"); break;
    case AtomOnDrop: node.resource_drop_action = inputAction(L, instance, "onDrop"); break;
    case AtomOnDropHover: node.resource_hover_action = inputAction(L, instance, "onDropHover"); break;
    case AtomAccepts: {
        if (!lua_istable(L, -1)) { luaL_error(L, "accepts must be an array"); }
        int table = lua_gettop(L);
        int count = lua_objlen(L, table);
        if (count > 4) { luaL_error(L, "accepts supports at most four resource types"); }
        int entries = 0;
        lua_pushnil(L);
        while (lua_next(L, table) != 0) {
            entries++;
            bool validKey = lua_type(L, -2) == LUA_TNUMBER && lua_tonumber(L, -2) >= 1
                && lua_tonumber(L, -2) <= count && std::floor(lua_tonumber(L, -2)) == lua_tonumber(L, -2);
            if (!validKey || lua_type(L, -1) != LUA_TSTRING) { luaL_error(L, "accepts must be a dense array of resource types"); }
            size_t length = 0;
            const char *value = lua_tolstring(L, -1, &length);
            uint32_t flag = length == 4 && std::memcmp(value, "file", 4) == 0 ? OMNI_RESOURCE_ACCEPT_FILE
                : length == 3 && std::memcmp(value, "url", 3) == 0 ? OMNI_RESOURCE_ACCEPT_URL
                : length == 4 && std::memcmp(value, "text", 4) == 0 ? OMNI_RESOURCE_ACCEPT_TEXT
                : length == 5 && std::memcmp(value, "image", 5) == 0 ? OMNI_RESOURCE_ACCEPT_IMAGE : 0;
            if (flag == 0) { luaL_error(L, "accepts contains an unknown resource type"); }
            node.resource_accepts |= flag;
            lua_pop(L, 1);
        }
        if (entries != count) { luaL_error(L, "accepts must be a dense array"); }
        break;
    }
    case AtomOnChange: node.action = actionField(L, instance, check); break;
    case AtomMaterial:
        node.flags = static_cast<uint16_t>(
            (node.flags & ~OMNI_NODE_MATERIAL_MASK) | (enumValue(L, -1, materialNames, materialCount, check) << OMNI_NODE_MATERIAL_SHIFT)
        );
        break;
    case AtomScroll:
        if (flagValue(L, check)) {
            node.flags |= OMNI_NODE_SCROLL;
        }
        break;
    case AtomMarquee:
        if (lua_type(L, -1) != LUA_TBOOLEAN) { luaL_error(L, "marquee must be a boolean"); }
        if (lua_toboolean(L, -1)) { node.behavior_flags |= OMNI_NODE_MARQUEE; }
        break;
    case AtomColor:
        colorField(L, check, node.color, node.color_role);
        if (node.color_role == 0 && (node.color & 0xFF) == 0 && lua_isstring(L, -1)) { node.color_role = firstRoleAtZeroOpacity; }
        break;
    case AtomName:
    case AtomApp: node.text = textField(L, instance, check); break;
    case AtomValue: {
        double value = numberValue(L, -1, check);
        node.series = static_cast<uint32_t>(std::fmax(0, std::fmin(1, value)) * 1000);
        break;
    }
    case AtomOnClick: node.action = actionField(L, instance, check); break;
    case AtomOnHover:
        node.hover_action = lua_type(L, -1) == LUA_TSTRING ? actionValue(L, instance) : inputAction(L, instance, "onHover");
        break;
    case AtomOnPress: node.press_action = inputAction(L, instance, "onPress"); break;
    case AtomOnGesture: node.gesture_action = inputAction(L, instance, "onGesture"); break;
    case AtomOnKey: node.key_action = inputAction(L, instance, "onKey"); break;
    case AtomOnOutsidePress: node.outside_press_action = inputAction(L, instance, "onOutsidePress"); break;
    case AtomPressScale:
        node.press_scale = inputNumber(L, -1, "pressScale", 0, maximumExtent);
        node.input_flags |= OMNI_INPUT_PRESS_SCALE;
        break;
    case AtomPressOpacity: node.press_opacity = inputNumber(L, -1, "pressOpacity", 0, 1); break;
    case AtomPressFill:
        colorField(L, check, node.press_fill, node.press_fill_role);
        node.input_flags |= OMNI_INPUT_PRESS_FILL;
        break;
    case AtomPressAnimate: {
        omni_wire_node animation{};
        readAnimate(L, animation, instance, check);
        node.press_motion = animation.motion;
        node.press_motion_curve = animation.motion_curve;
        node.press_motion_curve_ref = animation.motion_curve_ref;
        break;
    }
    case AtomOnCommit: node.input_commit_action = inputAction(L, instance, "onCommit"); break;
    case AtomOnCancel: node.input_cancel_action = inputAction(L, instance, "onCancel"); break;
    case AtomOnFocus: node.input_focus_action = inputAction(L, instance, "onFocus"); break;
    case AtomMaxLength: {
        inputNumber(L, -1, "maxLength", 0, 65536);
        double value = lua_tonumber(L, -1);
        if (std::floor(value) != value) { luaL_error(L, "maxLength must be an integer"); }
        node.input_max_length = static_cast<uint32_t>(value);
        break;
    }
    case AtomMultiline:
        if (!lua_isboolean(L, -1)) { luaL_error(L, "multiline must be a boolean"); }
        if (lua_toboolean(L, -1)) { node.input_flags |= OMNI_INPUT_MULTILINE; }
        break;
    case AtomEditable:
        if (!lua_isboolean(L, -1)) { luaL_error(L, "editable must be a boolean"); }
        if (!lua_toboolean(L, -1)) { node.behavior_flags |= OMNI_NODE_BEHAVIOR_INPUT_READ_ONLY; }
        break;
    case AtomWrap:
        if (!lua_isboolean(L, -1)) { luaL_error(L, "wrap must be a boolean"); }
        node.behavior_flags |= lua_toboolean(L, -1) ? OMNI_NODE_BEHAVIOR_WRAP : OMNI_NODE_BEHAVIOR_INPUT_NO_WRAP;
        break;
    case AtomFocus:
        if (!lua_isboolean(L, -1)) { luaL_error(L, "focus must be a boolean"); }
        node.input_flags |= OMNI_INPUT_FOCUS_PRESENT;
        if (lua_toboolean(L, -1)) { node.input_flags |= OMNI_INPUT_FOCUS_VALUE; }
        break;
    case AtomAppear: node.appear = readPresence(L, instance, check); break;
    case AtomExit: node.exit = readPresence(L, instance, check); break;
    case AtomHoverDelay: node.hover_delay = inputNumber(L, -1, "hoverDelay", 0, 60); break;
    case AtomHoverGrace: node.hover_grace = inputNumber(L, -1, "hoverGrace", 0, 60); break;
    case AtomGesture: readGesture(L, node, instance); break;
    case AtomGestureEvents: {
        const Name names[] = {{"boundary", 8}, {"all", 3}};
        if (inputEnum(L, "gestureEvents", names, 2) == 1) { node.input_flags |= OMNI_INPUT_GESTURE_ALL; }
        break;
    }
    case AtomFocusable:
        if (lua_toboolean(L, -1)) { node.input_flags |= OMNI_INPUT_FOCUSABLE; }
        break;
    case AtomFocusRing:
        if (!lua_isboolean(L, -1)) { luaL_error(L, "focusRing must be a boolean"); }
        if (!lua_toboolean(L, -1)) { node.options |= OMNI_NODE_OPTION_NO_FOCUS_RING; }
        break;
    case AtomKeys: readKeys(L, node, instance); break;
    case AtomScrollMomentum: {
        const Name names[] = {{"consume", 7}, {"deliver", 7}};
        if (inputEnum(L, "scrollMomentum", names, 2) == 1) { node.input_flags |= OMNI_INPUT_MOMENTUM_DELIVER; }
        break;
    }
    case AtomOnRightClick: node.secondary_action = actionField(L, instance, check); break;
    case AtomOnScroll: node.scroll_action = actionField(L, instance, check); break;
    case AtomHover: colorField(L, check, node.hover, node.hover_role); break;
    case AtomAnimate: readAnimate(L, node, instance, check); break;
    case AtomHoverAnimate: node.hover_motion = motionValue(L, -1, check); break;
    case AtomHoverMaterial: node.hover_material = enumValue(L, -1, materialNames, materialCount, check); break;
    case AtomLines: node.lines = static_cast<uint8_t>(countValue(L, check, 255)); break;
    case AtomFontSmoothing:
        if (!lua_isboolean(L, -1)) { luaL_error(L, "fontSmoothing must be a boolean"); }
        node.behavior_flags = lua_toboolean(L, -1)
            ? node.behavior_flags & ~OMNI_NODE_BEHAVIOR_NO_FONT_SMOOTHING
            : node.behavior_flags | OMNI_NODE_BEHAVIOR_NO_FONT_SMOOTHING;
        break;
    case AtomBridge:
        if (flagValue(L, check)) {
            node.options |= OMNI_NODE_OPTION_BRIDGE;
        }
        break;
    case AtomOpen: node.open_duration = durationValue(L, -1, check); break;
    case AtomClose: node.close_duration = durationValue(L, -1, check); break;
    case AtomEnter: readEnter(L, node, instance, check); break;
    case AtomD: node.text = textField(L, instance, check); break;
    case AtomViewBox:
        if (!lua_istable(L, -1)) {
            luaL_error(L, "viewBox must be a list of 4 numbers: x, y, width, height");
        }
        for (int i = 0; i < 4; i++) {
            lua_rawgeti(L, -1, i + 1);
            node.view_box[i] = floatValue(L, -1, check);
            lua_pop(L, 1);
        }
        break;
    case AtomEvenOdd:
        if (flagValue(L, check)) {
            node.options |= OMNI_NODE_OPTION_EVEN_ODD;
        }
        break;
    case AtomAttach:
        if (flagValue(L, check)) {
            node.options |= OMNI_NODE_OPTION_ATTACH;
        }
        break;
    case AtomMask:
        if (flagValue(L, check)) {
            node.options |= OMNI_NODE_OPTION_MASK;
        }
        break;
    case AtomPopout:
        if (flagValue(L, check)) {
            node.flags |= OMNI_NODE_OPENS_POPOUT;
        }
        break;
    case AtomSource: node.text = textField(L, instance, check); break;
    case AtomValues:
        if (!lua_istable(L, -1)) {
            luaL_error(L, "values must be a list of up to 4 numbers");
        }
        for (int i = 0; i < 4; i++) {
            lua_rawgeti(L, -1, i + 1);
            node.params[i] = floatValue(L, -1, check);
            lua_pop(L, 1);
        }
        break;
    case AtomFps: node.rate = static_cast<uint32_t>(countValue(L, check, 120)); break;
    case AtomPlaying:
        node.options = static_cast<uint8_t>(
            flagValue(L, check) ? node.options & ~OMNI_NODE_OPTION_LOOP_PAUSED : node.options | OMNI_NODE_OPTION_LOOP_PAUSED
        );
        break;
    case AtomSpeed: node.speed = std::max(floatValue(L, -1, check), 0.0f); break;
    case AtomAudio:
        if (flagValue(L, check)) {
            node.options |= OMNI_NODE_OPTION_AUDIO;
        }
        break;
    case AtomTarget: node.target = textField(L, instance, check); break;
    case AtomDx: node.dx = floatValue(L, -1, check); break;
    case AtomScale: node.scale = floatValue(L, -1, check); break;
    case AtomShadow: colorField(L, check, node.shadow, node.shadow_role); break;
    case AtomShadowRadius: node.shadow_radius = floatValue(L, -1, check); break;
    case AtomDy: node.dy = floatValue(L, -1, check); break;
    case AtomMenu:
        if (flagValue(L, check)) {
            node.flags |= OMNI_NODE_MENU;
        }
        break;
    case AtomPreview:
        if (flagValue(L, check)) {
            node.flags |= OMNI_NODE_PREVIEW;
        }
        break;
    case AtomDrag:
        if (flagValue(L, check)) {
            node.flags |= OMNI_NODE_DRAG;
        }
        break;
    case AtomDrop:
        if (flagValue(L, check)) {
            node.flags |= OMNI_NODE_DROP;
        }
        break;
    case AtomAlign: {
        uint16_t align = alignValues[enumValue(L, -1, alignNames, 9, check)];
        node.flags = static_cast<uint16_t>((node.flags & ~OMNI_NODE_ALIGN_MASK) | (align << OMNI_NODE_ALIGN_SHIFT));
        break;
    }
    default: break;
    }
}

uint32_t emptyPlaces(const omni_wire_node &node) {
    return (node.behavior_flags & OMNI_NODE_EMPTY_PLACES_MASK) >> OMNI_NODE_EMPTY_PLACES_SHIFT;
}

void setEmptyPlaces(omni_wire_node &node, uint32_t count) {
    static_assert(maximumNodes <= OMNI_NODE_EMPTY_PLACES_MASK >> OMNI_NODE_EMPTY_PLACES_SHIFT);
    node.behavior_flags = (node.behavior_flags & ~OMNI_NODE_EMPTY_PLACES_MASK) | count << OMNI_NODE_EMPTY_PLACES_SHIFT;
}

void encodeNodeContents(lua_State *L, int index, omni_instance *instance, int depth, bool placesOffsets);
bool sameInput(lua_State *L, int left, int right, int depth);

std::string componentProblem(const char *id, const char *message) {
    return "ui.component \"" + std::string(id) + "\": " + message;
}

std::string reportComponentFailure(lua_State *L, ShellPackage &package, int context, int message) {
    char text[513];
    copyValueMessage(L, message, text, sizeof text);
    lua_getref(L, package.componentFailureRef);
    lua_rawgetfield(L, context, "instance");
    lua_rawgetfield(L, -1, "id");
    std::string problem = componentProblem(lua_tostring(L, -1), text);
    lua_pop(L, 1);
    lua_pushstring(L, text);
    if (lua_pcall(L, 2, 0, 0) != LUA_OK) {
        lua_error(L);
    }
    return problem;
}

void setProblems(lua_State *L, RenderUnit &unit, std::vector<std::string> problems) {
    if (unit.problems == problems) { return; }
    unit.problems = std::move(problems);
    static_cast<omni_vm *>(lua_callbacks(L)->userdata)->problems.revision++;
}

void encodeNode(lua_State *L, int index, omni_instance *instance, int depth, bool placesOffsets) {
    ShellPackage &package = instance->vm->package;
    if (!package.hasComponentTrees) {
        encodeNodeContents(L, index, instance, depth, placesOffsets);
        return;
    }
    luaL_checkstack(L, 8, "component encode");
    lua_getref(L, package.componentTreesRef);
    lua_pushvalue(L, index);
    lua_rawget(L, -2);
    lua_remove(L, -2);
    if (instance->retaining != nullptr && lua_istable(L, -1)) {
        lua_rawgeti(L, -1, 1);
        bool mount = lua_isnumber(L, -1);
        uint64_t id = mount ? static_cast<uint64_t>(lua_tonumber(L, -1)) : 0;
        lua_pop(L, 1);
        if (mount) {
            for (const char *field : {"manipulationFollow", "reveal", "morph", "cursor", "pulse", "shadowOffset", "follow", "hit", "followRadius", "gradient", "backdrop", "rim"}) {
                lua_rawgetfield(L, index, field);
                if (!lua_isnil(L, -1)) { luaL_error(L, "%s must be declared on the component's rendered root", field); }
                lua_pop(L, 1);
            }
            RetainedSurface &surface = *instance->retaining;
            auto found = surface.units.find(id);
            if (found == surface.units.end()) { luaL_error(L, "the retained component view is no longer available"); }
            lua_rawgeti(L, -1, 3);
            int context = lua_gettop(L);
            bool staged = false;
            for (const MountInput &input : surface.pendingInputs) {
                if (input.unit != id) { continue; }
                lua_rawgetfield(L, context, "view");
                lua_getref(L, input.contextRef);
                lua_rawgetfield(L, -1, "view");
                bool equal = sameInput(L, lua_gettop(L) - 2, lua_gettop(L), 0);
                lua_pop(L, 3);
                if (!equal) { luaL_error(L, "repeated component mounts require equal size and props offers; configure distinct ids"); }
                staged = true;
                break;
            }
            if (!staged) {
                surface.pendingInputs.push_back({id});
                MountInput &input = surface.pendingInputs.back();
                input.contextRef = lua_ref(L, context);
                lua_rawgeti(L, context - 1, 2);
                input.functionRef = lua_ref(L, -1);
                lua_pop(L, 1);
            }
            int offer = lua_ref(L, context);
            lua_pop(L, 2);
            ViewOutput &output = *instance->encoding;
            if (output.nodes.size() >= maximumNodes) { luaL_error(L, "tree larger than %d nodes", static_cast<int>(maximumNodes)); }
            output.mounts.push_back({output.nodes.size(), id, offer});
            omni_wire_node marker{};
            FieldCheck check;
            lua_rawgetfield(L, index, "appear");
            if (!lua_isnil(L, -1)) { marker.appear = readPresence(L, instance, check); }
            lua_pop(L, 1);
            lua_rawgetfield(L, index, "exit");
            if (!lua_isnil(L, -1)) { marker.exit = readPresence(L, instance, check); }
            lua_pop(L, 1);
            marker.subtree_end = static_cast<int32_t>(output.nodes.size() + 1);
            output.nodes.push_back(marker);
            return;
        }
    }
    if (!lua_istable(L, -1)) {
        lua_pop(L, 1);
        encodeNodeContents(L, index, instance, depth, placesOffsets);
        return;
    }
    ComponentEncodeScope scope(instance, lua_gettop(L));
    encodeNodeContents(L, index, instance, depth, placesOffsets);
    lua_pop(L, 1);
}

const ElementType &elementType(const omni_wire_node &node) {
    size_t index = node.kind == 0 ? node.axis : node.kind + 2u;
    return elementTypes[index < std::size(elementTypes) ? index : 0];
}

size_t quotedLength(const char *text, size_t length) {
    if (length <= OMNI_PROBLEM_QUOTE_LIMIT) { return length; }
    length = OMNI_PROBLEM_QUOTE_LIMIT;
    while (length > 0 && (static_cast<unsigned char>(text[length]) & 0xC0) == 0x80) { length--; }
    return length;
}

std::string quoted(const char *text, size_t length) {
    size_t shown = quotedLength(text, length);
    std::string result = "\"";
    result.append(text, shown);
    return result + (shown < length ? "…\"" : "\"");
}

std::string joined(const std::vector<std::string> &names, const char *last) {
    std::string result;
    for (size_t index = 0; index < names.size(); index++) {
        if (index > 0) { result += index + 1 == names.size() ? last : ", "; }
        result += names[index];
    }
    return result;
}

std::string elementLabel(lua_State *L, int index, const omni_wire_node &node) {
    std::string label = elementType(node).name;
    lua_rawgetfield(L, index, "key");
    lua_rawgetfield(L, index, "id");
    if (node.kind == 0 && node.axis == 2 && lua_isstring(L, -1) && lua_rawequal(L, -1, -2)) { label = "ui.component"; }
    size_t length = 0;
    const char *key = lua_isstring(L, -2) ? lua_tolstring(L, -2, &length) : nullptr;
    if (key != nullptr) { label += " " + quoted(key, length); }
    lua_pop(L, 2);
    return label + ": ";
}

size_t nameDistance(const char *name, size_t length, const Name &candidate, size_t limit) {
    constexpr size_t longest = 32;
    if (length > longest || candidate.length > length + limit || length > candidate.length + limit) { return limit + 1; }
    auto same = [&](size_t left, size_t right) {
        return std::tolower(static_cast<unsigned char>(name[left])) == std::tolower(static_cast<unsigned char>(candidate.text[right]));
    };
    std::array<std::array<size_t, longest + 1>, longest + 1> cost{};
    for (size_t row = 0; row <= length; row++) { cost[row][0] = row; }
    for (size_t column = 0; column <= candidate.length; column++) { cost[0][column] = column; }
    for (size_t row = 1; row <= length; row++) {
        for (size_t column = 1; column <= candidate.length; column++) {
            size_t best = std::min({cost[row - 1][column] + 1, cost[row][column - 1] + 1,
                cost[row - 1][column - 1] + (same(row - 1, column - 1) ? 0 : 1)});
            if (row > 1 && column > 1 && same(row - 1, column - 2) && same(row - 2, column - 1)) {
                best = std::min(best, cost[row - 2][column - 2] + 1);
            }
            cost[row][column] = best;
        }
    }
    return cost[length][candidate.length];
}

struct Suggestion {
    const Name *name = nullptr;
    size_t distance = 0;
};

template <typename Allowed>
void suggest(Suggestion &suggestion, const char *text, size_t length, const Name *names, size_t count, Allowed allowed) {
    size_t limit = std::min(std::max<size_t>(1, length / 3), length == 0 ? 0 : length - 1);
    for (size_t index = 0; index < count; index++) {
        size_t distance = allowed(static_cast<int>(index)) ? nameDistance(text, length, names[index], limit) : limit + 1;
        if (distance <= limit && (suggestion.name == nullptr || distance < suggestion.distance)) {
            suggestion = {&names[index], distance};
        }
    }
}

std::string suggested(const Suggestion &suggestion) {
    return " Did you mean " + quoted(suggestion.name->text, suggestion.name->length) + "?";
}

std::string unknownField(const char *name, size_t length, const omni_wire_node &node) {
    Suggestion suggestion;
    const AtomSet &fields = elementType(node).fields;
    suggest(suggestion, name, length, atomNames, AtomCount, [&](int atom) {
        return fields.contains(atom) && !hostFields.contains(atom);
    });
    return quoted(name, length) + " is not a property." + (suggestion.name == nullptr ? "" : suggested(suggestion));
}

std::string unusedField(int atom) {
    if (atom == AtomMaxWidth) {
        return "\"maxWidth\" does nothing here. It works on ui.text, and on ui.row with marquee = true.";
    }
    if (atom == AtomWrap) {
        return "\"wrap\" does nothing here. It works on ui.input, and on ui.text without reserve or a quarter turn.";
    }
    std::vector<std::string> owners;
    for (const ElementType &type : elementTypes) {
        if (type.fields.contains(atom)) { owners.push_back(type.name); }
    }
    std::string result = quoted(atomNames[atom].text, atomNames[atom].length) + " does nothing here.";
    return owners.size() > 6 ? result : result + " It works on " + joined(owners, " and ") + ".";
}

std::string unusedOffset(int atom) {
    return quoted(atomNames[atom].text, atomNames[atom].length) + " does nothing in a row or column. It works in ui.stack.";
}

std::string acceptedValues(int atom, const char *part, const char *text, size_t length) {
    struct Choices { const Name *names; size_t count; };
    Choices lists[2]{};
    const char *otherwise = "Use a number.";
    bool curve = part != nullptr && std::strcmp(part, "curve") == 0;
    bool motion = part != nullptr && std::strcmp(part, "animate") == 0;
    switch (atom) {
    case AtomAlign: lists[0] = {alignNames, std::size(alignNames)}; break;
    case AtomStyle: lists[0] = {styleNames, styleCount}; break;
    case AtomWeight: lists[0] = {weightNames, std::size(weightNames)}; break;
    case AtomMaterial:
    case AtomHoverMaterial: lists[0] = {materialNames, materialCount}; break;
    case AtomHoverAnimate: lists[0] = {motionNames, motionPresets}; break;
    case AtomAnimate:
    case AtomPressAnimate: motion = part == nullptr; break;
    case AtomFill:
    case AtomBorder:
    case AtomColor:
    case AtomHover:
    case AtomShadow:
    case AtomPressFill: otherwise = "Use a color."; break;
    case AtomOnClick:
    case AtomOnRightClick:
    case AtomOnScroll:
    case AtomOnChange: otherwise = "Use a function or a command."; break;
    case AtomKey:
    case AtomText:
    case AtomReserve:
    case AtomName:
    case AtomApp:
    case AtomWindow:
    case AtomPid:
    case AtomPlaceholder:
    case AtomFont:
    case AtomHelp:
    case AtomImage:
    case AtomSource:
    case AtomTarget:
    case AtomD: otherwise = "Use text."; break;
    case AtomLoop: otherwise = "Use { from, to, seconds }."; break;
    case AtomCenter:
    case AtomStretch:
    case AtomFilled:
    case AtomTrail:
    case AtomScroll:
    case AtomBridge:
    case AtomEvenOdd:
    case AtomAttach:
    case AtomMask:
    case AtomPopout:
    case AtomPlaying:
    case AtomAudio:
    case AtomMenu:
    case AtomPreview:
    case AtomDrag:
    case AtomDrop: otherwise = "Use true or false."; break;
    default: break;
    }
    if (motion) {
        lists[0] = {motionNames, motionPresets};
        otherwise = "Use a motion, a curve or a number of seconds.";
    }
    if (motion || curve) { lists[1] = {curveNames, curveCount}; }
    if (curve) { otherwise = "Use a curve name or a list of numbers."; }
    Suggestion suggestion;
    for (const Choices &list : lists) {
        suggest(suggestion, text, length, list.names, list.count, [](int) { return true; });
    }
    if (suggestion.name != nullptr) { return suggested(suggestion); }
    if (lists[0].names == nullptr || lists[1].names != nullptr) { return std::string(" ") + otherwise; }
    std::vector<std::string> names;
    for (size_t index = 0; index < lists[0].count; index++) {
        names.push_back(quoted(lists[0].names[index].text, lists[0].names[index].length));
    }
    return " Use " + joined(names, " or ") + ".";
}

const char *pushWrongValue(lua_State *L, int index, int atom, const FieldCheck &check) {
    const char *part = check.partAtom == atom ? check.part : nullptr;
    lua_rawgetfield(L, index, atomNames[atom].text);
    if (part != nullptr) {
        lua_rawgetfield(L, -1, part);
        lua_remove(L, -2);
    }
    return part;
}

uint64_t wrongValueHash(lua_State *L, int index, int atom, const FieldCheck &check) {
    const char *part = pushWrongValue(L, index, atom, check);
    uint64_t hash = static_cast<uint64_t>(lua_type(L, -1));
    if (lua_type(L, -1) == LUA_TSTRING) {
        size_t length = 0;
        const char *text = lua_tolstring(L, -1, &length);
        size_t shown = quotedLength(text, length);
        hash = fnv1a(text, shown) * 2 + (shown < length ? 1 : 0);
    } else if (lua_type(L, -1) == LUA_TNUMBER) {
        double value = lua_tonumber(L, -1);
        std::memcpy(&hash, &value, sizeof hash);
    }
    lua_pop(L, 1);
    return part == nullptr ? hash : hash * 31 + fnv1a(part, std::strlen(part));
}

std::string wrongValue(lua_State *L, int index, int atom, const FieldCheck &check) {
    const char *part = pushWrongValue(L, index, atom, check);
    std::string name(atomNames[atom].text, atomNames[atom].length);
    if (part != nullptr) { name += std::string(".") + part; }
    std::string result = quoted(name.data(), name.size());
    size_t length = 0;
    const char *text = "";
    switch (lua_type(L, -1)) {
    case LUA_TSTRING:
        text = lua_tolstring(L, -1, &length);
        result += " can't be " + quoted(text, length) + ".";
        break;
    case LUA_TBOOLEAN: result += " can't be true."; break;
    case LUA_TNUMBER:
        text = lua_tolstring(L, -1, &length);
        result += " can't be " + std::string(text, length) + ".";
        break;
    default: result += " has a wrong value."; break;
    }
    result += acceptedValues(atom, part, text, length);
    lua_pop(L, 1);
    return result;
}

uint64_t mistakeKey(const omni_wire_node &node, uint64_t field) {
    return (node.key * 31 + field) * std::size(elementTypes) + static_cast<uint64_t>(&elementType(node) - elementTypes);
}

void reportMistakes(lua_State *L, int index, const omni_wire_node &node, const FieldCheck &check,
                    const AtomSet &mistakes, bool placesOffsets, int places, ScriptProblems &problems) {
    luaL_checkstack(L, 5, "mistakes");
    const AtomSet &fields = elementType(node).fields;
    bool leafWithChildren = places != 0 && node.kind > 1 && node.kind != 11;
    for (size_t word = 0; word < std::size(mistakes.words); word++) {
        for (uint64_t bits = mistakes.words[word]; bits != 0; bits &= bits - 1) {
            int atom = static_cast<int>(word * 64) + __builtin_ctzll(bits);
            bool misplaced = !fields.contains(atom) || atom == AtomWrap
                || (atom == AtomMaxWidth && !check.wrong.contains(atom));
            if (atom == AtomCount || (misplaced && leafWithChildren && boxFields.contains(atom))) { continue; }
            bool ignored = misplaced || (!placesOffsets && offsetFields.contains(atom));
            uint64_t key = mistakeKey(node, static_cast<uint64_t>(atom) + (ignored ? 0 : wrongValueHash(L, index, atom, check) * AtomCount));
            if (!problems.isNew(key)) { continue; }
            problems.add(key, elementLabel(L, index, node) + (misplaced ? unusedField(atom)
                : ignored ? unusedOffset(atom) : wrongValue(L, index, atom, check)));
        }
    }
    if (!mistakes.contains(AtomCount)) { return; }
    int iterator = 0;
    while ((iterator = lua_rawiter(L, index, iterator)) >= 0) {
        int atom = 0;
        size_t length = 0;
        const char *name = lua_type(L, -2) == LUA_TSTRING ? lua_tolstring(L, -2, &length) : nullptr;
        if (name != nullptr) { lua_tostringatom(L, -2, &atom); }
        if (atom < 0) {
            uint64_t key = mistakeKey(node, fnv1a(name, length));
            if (problems.isNew(key)) {
                problems.add(key, elementLabel(L, index, node) + unknownField(name, length, node));
            }
        }
        lua_pop(L, 2);
    }
}

void reportChild(lua_State *L, int index, const omni_wire_node &node, int place, ScriptProblems &problems) {
    size_t length = 0;
    const char *text = lua_type(L, -1) == LUA_TSTRING ? lua_tolstring(L, -1, &length) : nullptr;
    uint64_t key = mistakeKey(node, AtomCount * (2 * static_cast<uint64_t>(place) + (text == nullptr ? 0 : 1)));
    if (!problems.isNew(key)) { return; }
    luaL_checkstack(L, 3, "mistakes");
    std::string message = elementLabel(L, index, node) + "child " + std::to_string(place);
    message += text == nullptr ? " is not an element." : " is " + quoted(text, length) + ", not an element.";
    if (text != nullptr && node.kind == 2) { message += " Did you mean text = " + quoted(text, length) + "?"; }
    problems.add(key, std::move(message));
}

void readGlassVector(lua_State *L, int index, const char *field, float (&values)[2], double limit,
                     omni_instance *instance) {
    lua_rawgetfield(L, index, field);
    if (lua_isnil(L, -1)) { lua_pop(L, 1); return; }
    if (!lua_istable(L, -1)) { luaL_error(L, "%s must contain x and y", field); }
    int table = lua_gettop(L);
    int iterator = 0;
    int count = 0;
    while ((iterator = lua_rawiter(L, table, iterator)) >= 0) {
        countSteps(L, instance, 1);
        size_t length = 0;
        const char *key = lua_type(L, -2) == LUA_TSTRING ? lua_tolstring(L, -2, &length) : nullptr;
        if (key == nullptr || length != 1 || (key[0] != 'x' && key[0] != 'y')) {
            luaL_error(L, "%s supports only x and y", field);
        }
        values[key[0] == 'x' ? 0 : 1] = inputNumber(L, -1, field, -limit, limit);
        count++;
        lua_pop(L, 2);
    }
    if (count != 2) { luaL_error(L, "%s requires both x and y", field); }
    lua_pop(L, 1);
}

uint32_t readSpectrumShape(lua_State *L, int index, omni_wire_node &node, omni_instance *instance) {
    lua_rawgetfield(L, index, "spectrum");
    if (lua_isnil(L, -1)) { lua_pop(L, 1); return 0; }
    if (!lua_istable(L, -1)) { luaL_error(L, "ui.shape.spectrum must be a table"); }
    lua_rawgetfield(L, -1, "swell");
    const bool swell = !lua_isnil(L, -1);
    lua_pop(L, 1);
    if ((node.behavior_flags & 6) != 0
        || (!swell && (node.behavior_flags & OMNI_NODE_BEHAVIOR_GLASS_HIT_DISABLED) == 0)) {
        luaL_error(L, "spectrum requires a rectangular ui.shape with hit=false");
    }
    for (const char *field : {"animate", "morph", "reveal", "follow"}) {
        lua_rawgetfield(L, index, field);
        if (!lua_isnil(L, -1)) { luaL_error(L, "spectrum owns shape geometry and cannot combine with %s", field); }
        lua_pop(L, 1);
    }
    recipeFields(L, lua_gettop(L), {"band", "gain", "taper", "inset", "threshold", "response", "bounce", "swell"},
                 "shape spectrum", instance);
    float band = 0;
    if (!swell) {
        lua_rawgetfield(L, -1, "band");
        band = inputNumber(L, -1, "spectrum band", 0, 1);
        lua_pop(L, 1);
    }
    const float inset = inputField(L, "inset", 0, 0, 256);
    if (node.width <= 0 || node.height <= inset) {
        luaL_error(L, "spectrum requires positive explicit width and height greater than inset");
    }
    std::string recipe = "spectrum";
    recipeValues(L, recipe, ':', {band, inputField(L, "gain", 1, 0, 10), inputField(L, "taper", 1, 0, 1),
        inset, inputField(L, "threshold", 0, 0, 256),
        inputField(L, "response", 0.276f, 0.05, 2.5), inputField(L, "bounce", 0.43f, 0, 0.95)});
    if (swell) {
        lua_rawgetfield(L, -1, "swell");
        if (!lua_istable(L, -1)) { luaL_error(L, "spectrum.swell must be a table"); }
        recipeFields(L, lua_gettop(L), {"w", "h"}, "spectrum swell", instance);
        recipe += "|swell";
        recipeValues(L, recipe, ':', {inputField(L, "w", 0, 0, 256), inputField(L, "h", 0, 0, 256)});
        lua_pop(L, 1);
    }
    lua_pop(L, 1);
    node.options |= OMNI_NODE_OPTION_AUDIO;
    return internString(L, recipe.data(), recipe.size(), instance);
}

void readGlassNode(lua_State *L, int index, omni_wire_node &node, omni_instance *instance) {
    bool shape = node.kind == 12;
    const char *bodyFields[] = {
        "kind", "axis", "key", "w", "h", "grow", "gap", "pad", "center", "align", "dx", "dy", "scale", "rotate",
        "opacity", "animate", "open", "close", "enter", "appear", "exit", "fill", "blurRadius", "saturation",
        "shadow", "shadowRadius", "blend", "light", "shadowOffset", "morph", "backdrop", "rim", "gradient", "pulse"
    };
    const char *shapeFields[] = {"kind", "key", "w", "h", "grow", "align", "dx", "dy", "radius", "shape", "thickness", "morph",
        "animate", "rotate", "reveal", "follow", "hit", "followRadius", "pulse", "shadowOffset", "spectrum"};
    int count = lua_objlen(L, index);
    int children = 0;
    int iterator = 0;
    while ((iterator = lua_rawiter(L, index, iterator)) >= 0) {
        countSteps(L, instance, 1);
        if (lua_type(L, -2) == LUA_TNUMBER) {
            double key = lua_tonumber(L, -2);
            if (shape || !lua_istable(L, -1) || key < 1 || key > count || key != std::trunc(key)) {
                luaL_error(L, "ui.glass accepts a dense list of shapes and ui.shape accepts no children");
            }
            children++;
        } else {
            size_t length = 0;
            const char *key = lua_type(L, -2) == LUA_TSTRING ? lua_tolstring(L, -2, &length) : nullptr;
            auto allowed = [&](const char *field) { return key != nullptr && std::strlen(field) == length && std::memcmp(field, key, length) == 0; };
            bool valid = shape ? std::any_of(std::begin(shapeFields), std::end(shapeFields), allowed)
                               : std::any_of(std::begin(bodyFields), std::end(bodyFields), allowed);
            if (!valid) { luaL_error(L, "%s contains an unsupported property", shape ? "ui.shape" : "ui.glass"); }
        }
        lua_pop(L, 2);
    }
    if (children != count) { luaL_error(L, "ui.glass children must form a dense list"); }
    node.behavior_flags |= OMNI_NODE_BEHAVIOR_DECORATIVE;
    lua_pushvalue(L, index);
    if (shape) {
        lua_rawgetfield(L, index, "pulse");
        if (!lua_isnil(L, -1)) { luaL_error(L, "pulse is not supported on ui.shape"); }
        lua_pop(L, 1);
        const Name names[] = {{"rect", 4}, {"ellipse", 7}, {"frame", 5}};
        lua_rawgetfield(L, index, "shape");
        uint8_t variant = lua_isnil(L, -1) ? 0 : inputEnum(L, "ui.shape.shape", names, 3);
        lua_pop(L, 1);
        node.behavior_flags |= static_cast<uint32_t>(variant) << 1;
        lua_rawgetfield(L, index, "rotate");
        if (variant == 2 && !lua_isnil(L, -1)) { luaL_error(L, "rotate is not supported on frame shapes"); }
        lua_pop(L, 1);
        lua_rawgetfield(L, index, "thickness");
        if (variant != 2 && !lua_isnil(L, -1)) { luaL_error(L, "thickness is only supported on frame shapes"); }
        node.params[0] = variant == 2 ? (lua_isnil(L, -1) ? 8 : inputNumber(L, -1, "thickness", 0, 256)) : 0;
        if (variant == 2 && node.params[0] <= 0) { luaL_error(L, "frame thickness must be positive"); }
        lua_pop(L, 1);
        node.width = inputField(L, "w", -1, 0, maximumExtent);
        node.height = inputField(L, "h", -1, 0, maximumExtent);
        node.grow = inputField(L, "grow", 0, 0, maximumExtent);
        node.corner_radius = inputField(L, "radius", 0, 0, maximumExtent);
        node.dx = inputField(L, "dx", 0, -maximumExtent, maximumExtent);
        node.dy = inputField(L, "dy", 0, -maximumExtent, maximumExtent);
        node.rotate = inputField(L, "rotate", 0, -maximumExtent, maximumExtent);
        lua_rawgetfield(L, index, "follow");
        if (!lua_isnil(L, -1)) { node.shape_follow = recipeKey(L, -1, "ui.shape.follow", instance); }
        lua_pop(L, 1);
        if (!recipeBool(L, "hit", true)) { node.behavior_flags |= OMNI_NODE_BEHAVIOR_GLASS_HIT_DISABLED; }
        lua_rawgetfield(L, index, "followRadius");
        if (!lua_isnil(L, -1)) {
            if (node.shape_follow == 0) { luaL_error(L, "followRadius requires follow"); }
            const Name radii[] = {{"scaled", 6}, {"fixed", 5}};
            if (inputEnum(L, "followRadius", radii, 2) == 1) { node.behavior_flags |= OMNI_NODE_BEHAVIOR_GLASS_FIXED_RADIUS; }
        }
        lua_pop(L, 1);
        node.text = readSpectrumShape(L, index, node, instance);
    } else {
        node.axis = 2;
        lua_rawgetfield(L, index, "fill");
        if (lua_isnil(L, -1)) { node.fill = 0x3F47685Cu; }
        lua_pop(L, 1);
        lua_rawgetfield(L, index, "shadow");
        if (lua_isnil(L, -1)) { node.shadow = 0x0B0E1114u; }
        lua_pop(L, 1);
        node.blur_radius = inputField(L, "blurRadius", 6, 0, 64);
        node.saturation = inputField(L, "saturation", 1, 0, 3);
        node.shadow_radius = inputField(L, "shadowRadius", 6, 0, 64);
        float blend = inputField(L, "blend", 26, 0, 256);
        float light[2] = {-1, 0};
        float shadow[2] = {0, 1};
        readGlassVector(L, index, "light", light, 1, instance);
        readGlassVector(L, index, "shadowOffset", shadow, 256, instance);
        if (light[0] == 0 && light[1] == 0) { luaL_error(L, "light must be a nonzero vector"); }
        std::string recipe = "glass";
        recipe.reserve(192);
        for (float value : {blend, light[0], light[1], shadow[0], shadow[1]}) {
            recipe += ':';
            appendNumber(L, recipe, value);
        }
        node.shadow_offset_x = shadow[0];
        node.shadow_offset_y = shadow[1];
        float rim = inputField(L, "rim", 0.10f, 0, 1);
        bool backdrop = recipeBool(L, "backdrop", true);
        if (!backdrop) {
            for (const char *field : {"blurRadius", "saturation"}) {
                lua_rawgetfield(L, index, field);
                if (!lua_isnil(L, -1)) { luaL_error(L, "backdrop=false cannot declare blurRadius or saturation"); }
                lua_pop(L, 1);
            }
        }
        float angle = 90;
        lua_rawgetfield(L, index, "gradient");
        bool gradient = !lua_isnil(L, -1);
        if (gradient) {
            if (!lua_istable(L, -1)) { luaL_error(L, "gradient must contain from and to colours"); }
            recipeFields(L, lua_gettop(L), {"from", "to", "angle"}, "gradient", instance);
            for (const char *field : {"from", "to"}) {
                lua_rawgetfield(L, -1, field);
                if (lua_type(L, -1) != LUA_TSTRING && lua_type(L, -1) != LUA_TNUMBER) { luaL_error(L, "gradient colours are required"); }
                if (field[0] == 'f') { colorValue(L, node.gradient_from, node.gradient_from_role); }
                else { colorValue(L, node.gradient_to, node.gradient_to_role); }
                lua_pop(L, 1);
            }
            angle = inputField(L, "angle", 90, -maximumExtent, maximumExtent);
            node.behavior_flags |= OMNI_NODE_BEHAVIOR_GLASS_GRADIENT;
        }
        lua_pop(L, 1);
        if (rim != 0.10f || !backdrop || gradient) {
            recipe += "|optics";
            recipeValues(L, recipe, ':', {rim, backdrop ? 0.0f : 1.0f, angle});
        }
        if (recipe.size() > 256) { luaL_error(L, "glass recipe exceeds its size limit"); }
        node.text = internString(L, recipe.data(), recipe.size(), instance);
    }
    lua_pop(L, 1);
}

void encodeNodeContents(lua_State *L, int index, omni_instance *instance, int depth, bool placesOffsets) {
    if (depth > maximumDepth) {
        luaL_error(L, "tree deeper than %d", maximumDepth);
    }
    std::vector<omni_wire_node> &nodes = instance->encoding->nodes;
    if (nodes.size() >= maximumNodes) {
        luaL_error(L, "tree larger than %d nodes", static_cast<int>(maximumNodes));
    }
    luaL_checkstack(L, 4, "encode");
    omni_wire_node node{};
    node.width = -1;
    node.height = -1;
    node.opacity = 1;
    node.scale = 1;
    node.hover_opacity = -1;
    node.press_opacity = -1;
    node.open_duration = -1;
    node.close_duration = -1;
    node.enter_opacity = 1;
    node.enter_scale = 1;
    node.enter_to = 255;
    node.center_cross = 1;
    node.input_max_length = 65536;
    node.thumbnail = 128;
    node.blur_radius = -1;
    node.saturation = 1.8f;
    FieldCheck check;
    int places = 0;
    int iterator = 0;
    while ((iterator = lua_rawiter(L, index, iterator)) >= 0) {
        countSteps(L, instance, 1);
        if (lua_type(L, -2) == LUA_TSTRING) {
            int atom = -1;
            const char *name = lua_tostringatom(L, -2, &atom);
            check.read(atom);
            readField(L, atom, node, instance, check);
        } else if (lua_type(L, -2) == LUA_TNUMBER) {
            double place = lua_tonumber(L, -2);
            if (place > places && place <= maximumNodes) { places = static_cast<int>(place); }
        }
        lua_pop(L, 2);
    }
    AtomSet mistakes = check.mistakes(elementType(node).fields, placesOffsets);
    if (node.max_width > 0 && node.kind == 0 && (node.behavior_flags & OMNI_NODE_MARQUEE) == 0) { mistakes.insert(AtomMaxWidth); }
    if (node.kind == 2) {
        node.behavior_flags &= ~OMNI_NODE_BEHAVIOR_INPUT_NO_WRAP;
        if ((node.behavior_flags & OMNI_NODE_BEHAVIOR_WRAP) != 0
            && (node.reserve != 0 || (node.style & OMNI_STYLE_QUARTER) != 0)) { mistakes.insert(AtomWrap); }
    }
    if (node.kind != 2 || mistakes.contains(AtomWrap)) { node.behavior_flags &= ~OMNI_NODE_BEHAVIOR_WRAP; }
    if (!mistakes.empty()) { reportMistakes(L, index, node, check, mistakes, placesOffsets, places, instance->vm->problems); }
    if ((node.behavior_flags & bodyRecipeFields) != 0 && node.kind != 11) { luaL_error(L, "backdrop, rim and gradient require ui.glass"); }
    if ((node.behavior_flags & shapeRecipeFields) != 0 && node.kind != 12) { luaL_error(L, "follow, followRadius and hit require ui.shape"); }
    node.behavior_flags &= ~(bodyRecipeFields | shapeRecipeFields);
    if (node.reveal != 0) {
        lua_rawgetfield(L, index, "reveal");
        node.reveal = readRevealRecipe(L, instance, node.kind == 12);
        lua_pop(L, 1);
    }
    if (node.kind == 11 || node.kind == 12) { readGlassNode(L, index, node, instance); }
    if (node.morph != 0) {
        lua_rawgetfield(L, index, "morph");
        node.morph = readMorph(L, node.kind == 12, node.kind == 12 && (node.behavior_flags & 6) == 4, instance);
        lua_rawgetfield(L, -1, "trigger");
        if (lua_istable(L, -1) && recipeBool(L, "beat", false)) { node.options |= OMNI_NODE_OPTION_AUDIO; }
        lua_pop(L, 2);
    }
    if (node.texture_ref != 0 && node.kind != 7) { luaL_error(L, "texture is only supported on ui.shader"); }
    if ((node.appear != 0 || node.exit != 0) && (node.options & OMNI_NODE_OPTION_MASK) != 0) {
        luaL_error(L, "appear and exit cannot be placed on a mask; animate its enclosing visible container");
    }
    if (node.gesture_track != 0 && (node.options & OMNI_NODE_OPTION_MASK) != 0) {
        luaL_error(L, "gesture.track cannot be placed on a mask; track its enclosing visible container");
    }
    if ((node.flags & OMNI_NODE_OPENS_POPOUT) != 0 && node.action == 0) {
        node.action = OMNI_ACTION_POPOUT;
    }
    if (node.kind == 10) {
        if (node.key == 0) { luaL_error(L, "ui.input requires a stable key"); }
        if ((node.options & OMNI_NODE_OPTION_MASK) != 0) { luaL_error(L, "ui.input cannot be a mask"); }
        if (places != 0) { luaL_error(L, "ui.input does not accept children"); }
        lua_rawgetfield(L, index, "onChange");
        if (!lua_isnil(L, -1) && !lua_isfunction(L, -1)) { luaL_error(L, "onChange must be a function"); }
        lua_pop(L, 1);
        node.input_flags |= OMNI_INPUT_FOCUSABLE;
    }
    if (node.kind != 10 && (node.behavior_flags & (OMNI_NODE_BEHAVIOR_INPUT_READ_ONLY | OMNI_NODE_BEHAVIOR_INPUT_NO_WRAP)) != 0) {
        luaL_error(L, "editable requires ui.input, and wrap requires ui.input or ui.text");
    }
    if ((node.resource_drop_action != 0 || node.resource_hover_action != 0) && node.resource_accepts == 0) {
        luaL_error(L, "onDrop and onDropHover require accepts");
    }
    if (node.resource_accepts != 0 && (node.options & OMNI_NODE_OPTION_MASK) != 0) {
        luaL_error(L, "resource drops cannot target a mask; use its enclosing visible container");
    }
    if (node.resource_drag_action != 0 && node.resource_drag_ref == 0) {
        luaL_error(L, "onDragOut requires dragItems");
    }
    if (node.resource_drag_ref != 0) {
        if ((node.options & OMNI_NODE_OPTION_MASK) != 0) { luaL_error(L, "dragItems cannot be placed on a mask"); }
        if ((node.flags & (OMNI_NODE_DRAG | OMNI_NODE_DROP)) != 0 || node.target != 0) {
            luaL_error(L, "dragItems cannot share a node with WM drag, drop or target");
        }
        if (node.kind == 10 || node.kind == 8 || node.gesture_axis != 0) {
            luaL_error(L, "dragItems cannot share a node with input, slider or gesture");
        }
    }
    size_t self = nodes.size();
    nodes.push_back(node);
    bool overlays = node.axis == 2 || node.kind == 11;
    uint32_t empty = 0;
    for (int place = 1; place <= places; place++) {
        countSteps(L, instance, 1);
        int type = lua_rawgeti(L, index, place);
        if (type == LUA_TTABLE) {
            size_t child = nodes.size();
            encodeNode(L, lua_gettop(L), instance, depth + 1, overlays);
            setEmptyPlaces(nodes[child], empty);
            empty = 0;
        } else {
            if (type != LUA_TNIL && type != LUA_TBOOLEAN) { reportChild(L, index, node, place, instance->vm->problems); }
            empty++;
        }
        lua_pop(L, 1);
    }
    nodes[self].subtree_end = static_cast<int32_t>(nodes.size());
    if ((nodes[self].behavior_flags & OMNI_NODE_MARQUEE) != 0) {
        if (node.kind != 0 || node.axis != 0 || (node.flags & OMNI_NODE_SCROLL) == 0
            || nodes.size() != self + 2 || nodes[self + 1].kind != 2) {
            luaL_error(L, "marquee requires a scrolling row with one passive ui.text child");
        }
        nodes[self + 1].behavior_flags |= OMNI_NODE_BEHAVIOR_DECORATIVE;
    }
}

struct ValueReader {
    const uint8_t *cursor;
    const uint8_t *end;

    size_t remaining() const { return static_cast<size_t>(end - cursor); }

    bool read(void *out, size_t size) {
        if (remaining() < size) {
            return false;
        }
        std::memcpy(out, cursor, size);
        cursor += size;
        return true;
    }

    bool count(uint32_t &value) {
        return read(&value, sizeof value) && value <= remaining();
    }

    bool string(lua_State *L) {
        uint32_t length = 0;
        if (!count(length)) {
            return false;
        }
        lua_pushlstring(L, reinterpret_cast<const char *>(cursor), length);
        cursor += length;
        return true;
    }
};

bool pushValue(lua_State *L, ValueReader &reader, int depth, bool preserveNull = false, int depthLimit = -1) {
    uint8_t tag = 0;
    int limit = depthLimit < 0 ? (preserveNull ? 64 : maximumValueDepth) : depthLimit;
    if (depth > limit || !reader.read(&tag, 1) || !lua_checkstack(L, 6)) {
        return false;
    }
    switch (tag) {
    case OMNI_VALUE_NIL:
        if (preserveNull) { pushJSONNull(L); } else { lua_pushnil(L); }
        return true;
    case OMNI_VALUE_FALSE:
    case OMNI_VALUE_TRUE:
        lua_pushboolean(L, tag == OMNI_VALUE_TRUE);
        return true;
    case OMNI_VALUE_NUMBER: {
        double value = 0;
        if (!reader.read(&value, sizeof value) || (preserveNull && !std::isfinite(value))) {
            return false;
        }
        lua_pushnumber(L, value);
        return true;
    }
    case OMNI_VALUE_STRING:
        return reader.string(L);
    case OMNI_VALUE_ARRAY: {
        uint32_t count = 0;
        if (!reader.count(count)) {
            return false;
        }
        lua_createtable(L, static_cast<int>(count), 0);
        if (preserveNull) { markJSONArray(L, -1); }
        for (uint32_t i = 1; i <= count; i++) {
            if (!pushValue(L, reader, depth + 1, preserveNull, limit)) {
                return false;
            }
            lua_rawseti(L, -2, static_cast<int>(i));
        }
        lua_setreadonly(L, -1, true);
        return true;
    }
    case OMNI_VALUE_MAP: {
        uint32_t count = 0;
        if (!reader.count(count)) {
            return false;
        }
        lua_createtable(L, 0, static_cast<int>(count));
        for (uint32_t i = 0; i < count; i++) {
            if (!reader.string(L) || !pushValue(L, reader, depth + 1, preserveNull, limit)) {
                return false;
            }
            lua_rawset(L, -3);
        }
        lua_setreadonly(L, -1, true);
        return true;
    }
    default:
        return false;
    }
}

omni_instance *resolveInstance(ShellPackage &package, uint32_t id) {
    size_t slot = id & 0xFFFF;
    if (slot >= package.instances.size() || package.generations[slot] != (id >> 16)) {
        return nullptr;
    }
    return package.instances[slot];
}

omni_instance *scriptInstance(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    if (vm->package.services == nullptr || !scriptOwnerIsLive(L)) { return nullptr; }
    return resolveInstance(vm->package, scriptDisplay(L));
}

int dataIndex(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    omni_instance *instance = resolveInstance(vm->package, static_cast<uint32_t>(lua_tonumber(L, lua_upvalueindex(2))));
    if (instance == nullptr || scriptInstance(L) != instance) {
        luaL_error(L, "ctx.data is only readable by its own instance");
    }
    lua_pushvalue(L, 2);
    lua_rawget(L, lua_upvalueindex(3));
    if (lua_isnumber(L, -1)) {
        uint64_t bit = 1ull << lua_tointeger(L, -1);
        instance->deps |= bit;
        if (instance->encoding != nullptr) {
            instance->encoding->broadDeps |= bit;
        }
    }
    lua_pop(L, 1);
    lua_pushvalue(L, 2);
    lua_rawget(L, lua_upvalueindex(1));
    return 1;
}

int readOnlyData(lua_State *L) {
    luaL_error(L, "ctx.data is read-only");
}

int selectData(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    omni_instance *instance = resolveInstance(vm->package, static_cast<uint32_t>(lua_tonumber(L, lua_upvalueindex(1))));
    if (instance == nullptr || scriptInstance(L) != instance) {
        luaL_error(L, "ctx.select is only readable by its own instance");
    }
    int count = lua_gettop(L);
    if (count < 1 || count > maximumValueDepth + 1 || lua_type(L, 1) != LUA_TSTRING) {
        luaL_error(L, "ctx.select requires a data key and at most %d path keys", maximumValueDepth);
    }
    for (int index = 2; index <= count; index++) {
        int type = lua_type(L, index);
        double number = type == LUA_TNUMBER ? lua_tonumber(L, index) : 0;
        if (type != LUA_TSTRING && (type != LUA_TNUMBER || !std::isfinite(number) || std::trunc(number) != number)) {
            luaL_error(L, "ctx.select path keys must be strings or integers");
        }
    }
    luaL_checkstack(L, 4, "select");
    lua_getref(L, vm->package.dataKeysRef);
    lua_pushvalue(L, 1);
    lua_rawget(L, -2);
    if (!lua_isnumber(L, -1)) {
        luaL_error(L, "ctx.select requires a known data key");
    }
    uint64_t bit = 1ull << lua_tointeger(L, -1);
    lua_pop(L, 2);
    if (bit == vm->package.barBit && count > 1 && lua_type(L, 2) == LUA_TSTRING && std::strcmp(lua_tostring(L, 2), "style") == 0) {
        bit = OMNI_DEPS_BAR_STYLE;
    }
    instance->deps |= bit;
    lua_getref(L, instance->dataRef);
    for (int index = 1; index <= count; index++) {
        if (!lua_istable(L, -1)) {
            lua_pop(L, 1);
            lua_pushnil(L);
            break;
        }
        lua_pushvalue(L, index);
        lua_rawget(L, -2);
        lua_remove(L, -2);
    }
    if (ViewOutput *view = instance->encoding) {
        if (lua_istable(L, -1) || view->selections.size() >= maximumSelections) {
            view->broadDeps |= bit;
        } else if ((view->broadDeps & bit) == 0) {
            view->selections.emplace_back();
            DataSelection &selection = view->selections.back();
            selection.root = bit;
            for (int index = 1; index <= count; index++) {
                selection.path[selection.count] = lua_ref(L, index);
                selection.count++;
            }
            selection.value = lua_ref(L, -1);
        }
    }
    return 1;
}

void buildContext(lua_State *P, omni_instance *instance) {
    lua_newtable(P);
    lua_getref(P, instance->vm->package.componentListRef);
    lua_setfield(P, -2, "components");
    instance->dataRef = lua_ref(P, -1);
    lua_newtable(P);
    lua_newtable(P);
    lua_pushvalue(P, -3);
    lua_pushnumber(P, instance->id);
    lua_getref(P, instance->vm->package.dataKeysRef);
    lua_pushcclosurek(P, dataIndex, "data", 3, nullptr);
    lua_setfield(P, -2, "__index");
    lua_pushcfunction(P, readOnlyData, "data");
    lua_setfield(P, -2, "__newindex");
    lua_pushboolean(P, false);
    lua_setfield(P, -2, "__metatable");
    lua_setreadonly(P, -1, true);
    lua_setmetatable(P, -2);
    lua_setreadonly(P, -1, true);
    lua_newtable(P);
    lua_pushvalue(P, -2);
    lua_setfield(P, -2, "data");
    lua_pushnumber(P, instance->id);
    lua_pushcclosure(P, selectData, "select", 1);
    lua_setfield(P, -2, "select");
    lua_newtable(P);
    instance->stateRef = lua_ref(P, -1);
    lua_setfield(P, -2, "state");
    lua_getref(P, instance->vm->package.formatRef);
    lua_setfield(P, -2, "format");
    instance->ctxRef = lua_ref(P, -1);
    lua_settop(P, 0);
}

int componentContext(lua_State *L) {
    auto *instance = scriptInstance(L);
    if (instance == nullptr || instance->encoding == nullptr) {
        luaL_error(L, "components can only be evaluated during a render");
    }
    instance->deps |= instance->vm->package.componentsBit;
    instance->encoding->broadDeps |= instance->vm->package.componentsBit;
    lua_getref(L, instance->ctxRef);
    return 1;
}

int componentCall(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    luaL_checktype(L, 1, LUA_TFUNCTION);
    luaL_checktype(L, 2, LUA_TTABLE);
    int arguments = lua_gettop(L) - 1;
    int status;
    {
        ComponentOwnerScope scope(L, vm->package, 2);
        omni_owner_token owner = scriptOwner(L);
        status = lua_pcall(L, arguments, 1, 0);
        invalidateOwner(vm, owner);
    }
    if (status == LUA_ERRMEM || vm->latched) {
        lua_error(L);
    }
    lua_pushboolean(L, status == LUA_OK);
    lua_insert(L, -2);
    return 2;
}

struct ComponentValueBudget {
    size_t bytes = 0;
    std::array<const void *, maximumDepth + 1> parents{};
};

void copyComponentValue(lua_State *L, int index, int depth, ComponentValueBudget &budget) {
    if (depth > maximumDepth) {
        luaL_error(L, "component props exceed depth 64");
    }
    luaL_checkstack(L, 6, "component props");
    int type = lua_type(L, index);
    size_t size = type == LUA_TTABLE ? 5 : type == LUA_TNUMBER ? 9 : 1;
    if (type == LUA_TSTRING) {
        size_t length = 0;
        lua_tolstring(L, index, &length);
        size = 5 + length;
    }
    budget.bytes += size;
    if (budget.bytes > 64 * 1024) {
        luaL_error(L, "component props exceed 64 KiB");
    }
    if (type == LUA_TNIL || type == LUA_TBOOLEAN || type == LUA_TSTRING) {
        lua_pushvalue(L, index);
        return;
    }
    if (type == LUA_TNUMBER) {
        if (!std::isfinite(lua_tonumber(L, index))) {
            luaL_error(L, "component props require finite numbers");
        }
        lua_pushvalue(L, index);
        return;
    }
    if (type != LUA_TTABLE) {
        luaL_error(L, "component props require value data");
    }
    const void *identity = lua_topointer(L, index);
    for (int level = 0; level < depth; level++) {
        if (budget.parents[level] == identity) {
            luaL_error(L, "component props must be acyclic");
        }
    }
    budget.parents[depth] = identity;
    int arrayLength = lua_objlen(L, index);
    int arrayEntries = 0;
    int mapEntries = 0;
    lua_newtable(L);
    int target = lua_gettop(L);
    int iterator = 0;
    while ((iterator = lua_rawiter(L, index, iterator)) >= 0) {
        if (lua_type(L, -2) == LUA_TSTRING) {
            mapEntries++;
            size_t length = 0;
            lua_tolstring(L, -2, &length);
            budget.bytes += length + 4;
        } else if (lua_type(L, -2) == LUA_TNUMBER) {
            double key = lua_tonumber(L, -2);
            if (key < 1 || key > arrayLength || key != std::floor(key)) {
                luaL_error(L, "component props require dense arrays or string-keyed records");
            }
            arrayEntries++;
        } else {
            luaL_error(L, "component props require dense arrays or string-keyed records");
        }
        if (mapEntries != 0 && arrayEntries != 0) {
            luaL_error(L, "component props cannot mix array and record keys");
        }
        lua_pushvalue(L, -2);
        copyComponentValue(L, lua_gettop(L) - 1, depth + 1, budget);
        lua_rawset(L, target);
        lua_pop(L, 2);
    }
    if (arrayEntries != 0 && arrayEntries != arrayLength) {
        luaL_error(L, "component props require dense arrays");
    }
    lua_setreadonly(L, target, true);
}

int componentProps(lua_State *L) {
    ComponentValueBudget budget;
    if (lua_gettop(L) == 0) {
        lua_pushnil(L);
    }
    copyComponentValue(L, 1, 0, budget);
    return 1;
}

bool sameInput(lua_State *L, int left, int right, int depth) {
    if (lua_rawequal(L, left, right)) { return true; }
    if (depth > maximumDepth + 2 || lua_type(L, left) != LUA_TTABLE || lua_type(L, right) != LUA_TTABLE) { return false; }
    luaL_checkstack(L, 5, "component input comparison");
    left = lua_absindex(L, left);
    right = lua_absindex(L, right);
    int leftCount = 0;
    int cursor = 0;
    while ((cursor = lua_rawiter(L, left, cursor)) >= 0) {
        leftCount++;
        lua_pushvalue(L, -2);
        lua_rawget(L, right);
        bool equal = sameInput(L, lua_gettop(L) - 1, lua_gettop(L), depth + 1);
        lua_pop(L, 3);
        if (!equal) { return false; }
    }
    int rightCount = 0;
    cursor = 0;
    while ((cursor = lua_rawiter(L, right, cursor)) >= 0) {
        rightCount++;
        lua_pop(L, 2);
    }
    return leftCount == rightCount;
}

bool sameOwner(omni_owner_token left, omni_owner_token right) {
    return left.generation == right.generation && left.owner == right.owner && left.epoch == right.epoch;
}

int componentRenderer(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    luaL_checktype(L, 1, LUA_TFUNCTION);
    lua_unref(L, vm->package.componentRenderRef);
    vm->package.componentRenderRef = lua_ref(L, 1);
    return 0;
}

int componentMount(lua_State *L) {
    auto *instance = scriptInstance(L);
    if (instance == nullptr || instance->retaining == nullptr || instance->encoding == nullptr) {
        luaL_error(L, "a component mount requires an active composition");
    }
    luaL_checktype(L, 1, LUA_TFUNCTION);
    luaL_checktype(L, 2, LUA_TTABLE);
    lua_rawgetfield(L, 2, "view");
    lua_rawgetfield(L, -1, "name");
    size_t length = 0;
    const char *name = luaL_checklstring(L, -1, &length);
    std::string viewName(name, length);
    lua_pop(L, 2);
    omni_owner_token owner;
    {
        ComponentOwnerScope scope(L, instance->vm->package, 2);
        owner = scriptOwner(L);
    }
    RetainedSurface &surface = *instance->retaining;
    RenderUnit *unit = nullptr;
    for (auto &entry : surface.units) {
        if (sameOwner(entry.second->owner, owner) && entry.second->name == viewName) {
            unit = entry.second.get();
            break;
        }
    }
    if (unit == nullptr) {
        if (surface.units.size() >= maximumNodes || surface.nextUnit >= (1ull << 53)) {
            luaL_error(L, "too many retained component views");
        }
        auto created = std::make_unique<RenderUnit>();
        created->id = surface.nextUnit++;
        created->owner = owner;
        created->name = std::move(viewName);
        unit = created.get();
        surface.units.emplace(unit->id, std::move(created));
    }
    lua_newtable(L);
    lua_getref(L, instance->vm->package.componentTreesRef);
    lua_pushvalue(L, -2);
    lua_createtable(L, 3, 0);
    lua_pushnumber(L, static_cast<double>(unit->id));
    lua_rawseti(L, -2, 1);
    lua_pushvalue(L, 1);
    lua_rawseti(L, -2, 2);
    lua_pushvalue(L, 2);
    lua_rawseti(L, -2, 3);
    lua_setreadonly(L, -1, true);
    lua_rawset(L, -3);
    lua_pop(L, 1);
    instance->vm->package.hasComponentTrees = true;
    return 1;
}

int componentActivities(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    luaL_checktype(L, 1, LUA_TFUNCTION);
    lua_unref(L, vm->package.componentActivitiesRef);
    vm->package.componentActivitiesRef = lua_ref(L, 1);
    return 0;
}

bool activityDependsOn(omni_instance *instance, uint32_t owner, uint32_t target, std::array<bool, 65> &seen) {
    if (owner == target) { return true; }
    if (owner >= seen.size() || seen[owner]) { return false; }
    seen[owner] = true;
    auto found = instance->activities.find(owner);
    if (found == instance->activities.end()) { return false; }
    for (uint32_t dependency : found->second->cache.activities) {
        if (activityDependsOn(instance, dependency, target, seen)) { return true; }
    }
    return false;
}

int componentActivity(lua_State *L) {
    auto *instance = scriptInstance(L);
    if (instance == nullptr || instance->encoding == nullptr) { luaL_error(L, "activity can only be read by a retained unit"); }
    luaL_checktype(L, 1, LUA_TTABLE);
    omni_owner_token owner;
    {
        ComponentOwnerScope scope(L, instance->vm->package, 1);
        owner = scriptOwner(L);
    }
    auto found = instance->activities.find(owner.owner);
    if (found == instance->activities.end() || !sameOwner(found->second->owner, owner)) {
        lua_pushnil(L);
        return 1;
    }
    if (instance->activityEvaluating != 0) {
        std::array<bool, 65> seen{};
        if (activityDependsOn(instance, owner.owner, instance->activityEvaluating, seen)) {
            luaL_error(L, "component activity dependencies cannot contain a cycle");
        }
    }
    auto &reads = instance->encoding->activities;
    if (std::find(reads.begin(), reads.end(), owner.owner) == reads.end()) { reads.push_back(owner.owner); }
    RenderUnit &unit = *found->second;
    if (unit.valueRef == LUA_NOREF) { lua_pushnil(L); } else { lua_getref(L, unit.valueRef); }
    return 1;
}

template <typename Visitor>
void visitUnits(omni_vm *vm, Visitor visit) {
    for (omni_instance *instance : vm->package.instances) {
        if (instance == nullptr) { continue; }
        for (RetainedSurface &surface : instance->retained) {
            visit(surface.root);
            for (auto &entry : surface.units) { visit(*entry.second); }
        }
        for (auto &entry : instance->activities) { visit(*entry.second); }
    }
}

void invalidateMetadata(omni_vm *vm) {
    vm->problems.revision++;
    visitUnits(vm, [&](RenderUnit &unit) {
        if ((unit.cache.deps & vm->package.componentsBit) != 0) { unit.dirty = true; }
    });
}

int componentMessage(lua_State *L) {
    char text[513];
    copyValueMessage(L, 1, text, sizeof text);
    lua_pushstring(L, text);
    return 1;
}

int componentSet(lua_State *L) {
    luaL_checktype(L, 1, LUA_TTABLE);
    luaL_checktype(L, 2, LUA_TSTRING);
    lua_settop(L, 3);
    lua_pushvalue(L, 2);
    lua_rawget(L, 1);
    bool changed = !lua_rawequal(L, 3, 4);
    lua_pop(L, 1);
    lua_setreadonly(L, 1, false);
    lua_rawset(L, 1);
    lua_setreadonly(L, 1, true);
    if (changed) {
        auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
        lua_getref(L, vm->package.componentOwnersRef);
        lua_pushvalue(L, 1);
        lua_rawget(L, -2);
        bool registered = lua_isnumber(L, -1);
        lua_pop(L, 2);
        if (registered) {
            ComponentOwnerScope scope(L, vm->package, 1);
            invalidateOwner(vm, scriptOwner(L));
        } else { invalidateMetadata(vm); }
    }
    return 0;
}

int componentReport(lua_State *L) {
    std::vector<std::string> &evaluated = static_cast<omni_vm *>(lua_callbacks(L)->userdata)->problems.evaluated;
    std::string problem = componentProblem(luaL_checkstring(L, 1), luaL_checkstring(L, 2));
    if (evaluated.size() < OMNI_PROBLEM_LIMIT && std::find(evaluated.begin(), evaluated.end(), problem) == evaluated.end()) {
        evaluated.push_back(std::move(problem));
    }
    return 0;
}

int componentAlive(lua_State *L) {
    luaL_checktype(L, 1, LUA_TTABLE);
    componentServiceOwner(L, 1, lua_toboolean(L, 2), lua_toboolean(L, 3), lua_toboolean(L, 4));
    return 0;
}

int componentTag(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    luaL_checktype(L, 1, LUA_TTABLE);
    luaL_checktype(L, 2, LUA_TTABLE);
    lua_getref(L, vm->package.componentTreesRef);
    lua_pushvalue(L, 1);
    lua_pushvalue(L, 2);
    lua_rawset(L, -3);
    vm->package.hasComponentTrees = true;
    return 0;
}

int componentReloader(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    luaL_checktype(L, 1, LUA_TFUNCTION);
    lua_unref(L, vm->package.componentRetireRef);
    vm->package.componentRetireRef = lua_ref(L, 1);
    return 0;
}

int componentReceiver(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    luaL_checktype(L, 1, LUA_TFUNCTION);
    lua_unref(L, vm->package.componentReceiverRef);
    vm->package.componentReceiverRef = lua_ref(L, 1);
    return 0;
}

int componentConfigure(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    luaL_checktype(L, 1, LUA_TFUNCTION);
    luaL_checktype(L, 2, LUA_TFUNCTION);
    vm->package.componentConfigRef = lua_ref(L, 1);
    vm->package.componentFailureRef = lua_ref(L, 2);
    return 0;
}

int componentPublish(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    luaL_checktype(L, 1, LUA_TTABLE);
    ShellPackage &package = vm->package;
    int next = lua_ref(L, 1);
    lua_unref(L, package.componentListRef);
    package.componentListRef = next;
    package.componentRevision++;
    invalidateMetadata(vm);
    for (omni_instance *instance : package.instances) {
        if (instance == nullptr) {
            continue;
        }
        lua_getref(L, instance->dataRef);
        lua_pushvalue(L, 1);
        lua_setfield(L, -2, "components");
        lua_pop(L, 1);
    }
    return 0;
}

bool needsRender(omni_instance *instance, const ViewOutput &output, uint64_t changed) noexcept {
    if ((output.deps & changed & instance->vm->package.componentsBit) != 0) {
        return true;
    }
    if (!output.ready || (output.broadDeps & changed) != 0) {
        return true;
    }
    if ((output.deps & changed) == 0) {
        return false;
    }
    lua_State *L = instance->vm->thread;
    int top = lua_gettop(L);
    try {
        if (!lua_checkstack(L, 4)) {
            return true;
        }
        for (const DataSelection &selection : output.selections) {
            if ((selection.root & changed) == 0) {
                continue;
            }
            lua_getref(L, instance->dataRef);
            for (int index = 0; index < selection.count; index++) {
                if (!lua_istable(L, -1)) {
                    lua_pop(L, 1);
                    lua_pushnil(L);
                    break;
                }
                lua_getref(L, selection.path[index]);
                lua_rawget(L, -2);
                lua_remove(L, -2);
            }
            lua_getref(L, selection.value);
            bool same = lua_rawequal(L, -1, -2) != 0;
            lua_settop(L, top);
            if (!same) {
                return true;
            }
        }
        return false;
    } catch (...) {
        lua_settop(L, top);
        return true;
    }
}

void publishOutput(omni_instance *instance, ViewOutput &view, omni_render_stats *stats, bool force) {
    ShellPackage &package = instance->vm->package;
    size_t nodeBytes = view.nodes.size() * sizeof(omni_wire_node);
    const auto *previous = reinterpret_cast<const omni_wire_header *>(view.output.data());
    bool same = !force && package.pendingCount == 0 && view.output.size() >= sizeof(omni_wire_header) + nodeBytes
        && previous->node_count == view.nodes.size() && previous->deps == instance->deps
        && std::memcmp(view.output.data() + sizeof(omni_wire_header), view.nodes.data(), nodeBytes) == 0;
    if (!same) {
        uint32_t flags = 0;
        for (const omni_wire_node &node : view.nodes) {
            if (node.options & OMNI_NODE_OPTION_AUDIO) {
                flags |= OMNI_WIRE_AUDIO;
            }
        }
        omni_wire_header header;
        std::memset(&header, 0, sizeof header);
        header.magic = OMNI_WIRE_MAGIC;
        header.node_count = static_cast<uint32_t>(view.nodes.size());
        header.string_count = package.pendingCount;
        header.flags = flags;
        header.deps = instance->deps;
        header.epoch = package.epoch;
        view.output.clear();
        auto *headerBytes = reinterpret_cast<const uint8_t *>(&header);
        view.output.insert(view.output.end(), headerBytes, headerBytes + sizeof header);
        auto *nodeBytesStart = reinterpret_cast<const uint8_t *>(view.nodes.data());
        view.output.insert(view.output.end(), nodeBytesStart, nodeBytesStart + nodeBytes);
        view.output.insert(view.output.end(), package.pendingStrings.begin(), package.pendingStrings.end());
        stats->new_strings = package.pendingCount;
        package.pendingStrings.clear();
        package.pendingCount = 0;
        stats->changed = 1;
    }
}

void clearCache(lua_State *L, ViewOutput &cache) {
    clearSelections(L, cache);
    lua_unref(L, cache.actionsRef);
    cache.actionsRef = LUA_NOREF;
    for (const UnitMount &mount : cache.mounts) { lua_unref(L, mount.contextRef); }
    cache.activities.clear();
    cache.resources.clear();
    cache.nodes.clear();
    cache.mounts.clear();
    cache.output.clear();
}

void clearUnit(lua_State *L, RenderUnit &unit, RetainedSurface *surface = nullptr) {
    for (ActionPublication &publication : unit.actions) {
        if (surface != nullptr && publication.first != 0) { surface->actions.erase(publication.first); }
        lua_unref(L, publication.ref);
        publication = ActionPublication{};
    }
    lua_unref(L, unit.valueRef);
    unit.valueRef = LUA_NOREF;
    clearCache(L, unit.cache);
    lua_unref(L, unit.functionRef);
    lua_unref(L, unit.contextRef);
    unit.functionRef = unit.contextRef = LUA_NOREF;
    unit.actionDirty = unit.actionChanged = false;
    unit.failure = OMNI_OK;
    setProblems(L, unit, {});
}

void clearMountInputs(lua_State *L, RetainedSurface &surface) {
    for (MountInput &input : surface.pendingInputs) {
        lua_unref(L, input.functionRef);
        lua_unref(L, input.contextRef);
    }
    surface.pendingInputs.clear();
}

void clearRetained(lua_State *L, RetainedSurface &surface) {
    clearMountInputs(L, surface);
    clearUnit(L, surface.root, &surface);
    clearCache(L, surface.scratch);
    for (auto &entry : surface.units) { clearUnit(L, *entry.second, &surface); }
    surface.units.clear();
    surface.actions.clear();
    surface.active = false;
    surface.assemble = false;
    surface.forcePublish = false;
    surface.root.dirty = true;
}

bool measureRetained(lua_State *L, RetainedSurface &surface, const ViewOutput &cache, RenderUnit &replacing,
                     const ViewOutput &replacement, std::unordered_map<uint64_t, int> &seen,
                     std::array<uint64_t, maximumDepth + 1> &path, size_t depth, size_t &count) {
    if (depth > maximumDepth || cache.nodes.size() > maximumNodes - count) { return false; }
    count += cache.nodes.size();
    for (const UnitMount &mount : cache.mounts) {
        auto found = surface.units.find(mount.unit);
        if (found == surface.units.end()) { return false; }
        if (std::find(path.begin(), path.begin() + depth, mount.unit) != path.begin() + depth) { return false; }
        auto prior = seen.emplace(mount.unit, mount.contextRef);
        if (!prior.second) {
            lua_getref(L, prior.first->second);
            lua_rawgetfield(L, -1, "view");
            lua_getref(L, mount.contextRef);
            lua_rawgetfield(L, -1, "view");
            bool equal = sameInput(L, lua_gettop(L) - 2, lua_gettop(L), 0);
            lua_pop(L, 4);
            if (!equal) { return false; }
            continue;
        }
        path[depth] = mount.unit;
        RenderUnit &unit = *found->second;
        if (!measureRetained(L, surface, &unit == &replacing ? replacement : unit.cache,
                             replacing, replacement, seen, path, depth + 1, count)) { return false; }
    }
    return true;
}

bool measureExpanded(RetainedSurface &surface, const ViewOutput &cache, size_t start, size_t end,
                     size_t depth, size_t &count, RenderUnit *replacing = nullptr, const ViewOutput *replacement = nullptr) {
    if (start == end) { return true; }
    if (depth > maximumDepth) { return false; }
    for (size_t index = start; index < end;) {
        auto mount = std::lower_bound(cache.mounts.begin(), cache.mounts.end(), index,
                                     [](const UnitMount &value, size_t offset) { return value.offset < offset; });
        if (mount != cache.mounts.end() && mount->offset == index) {
            auto found = surface.units.find(mount->unit);
            if (found == surface.units.end()) { return false; }
            if (!found->second->live) { index++; continue; }
            const ViewOutput &child = found->second.get() == replacing ? *replacement : found->second->cache;
            if (!measureExpanded(surface, child, 0, child.nodes.size(), depth, count, replacing, replacement)) { return false; }
            index++;
        } else {
            if (++count > maximumNodes) { return false; }
            size_t next = static_cast<size_t>(cache.nodes[index].subtree_end);
            if (next <= index || next > end) { return false; }
            if (!measureExpanded(surface, cache, index + 1, next, depth + 1, count, replacing, replacement)) { return false; }
            index = next;
        }
    }
    return true;
}

void mergeFailureDependencies(ViewOutput &cache, const ViewOutput &scratch, uint64_t deps) {
    cache.deps |= deps;
    cache.broadDeps |= deps;
    cache.ready = true;
    for (const ResourceRead &read : scratch.resources) {
        if (std::none_of(cache.resources.begin(), cache.resources.end(), [&](const auto &value) { return sameResource(value, read); })) {
            cache.resources.push_back(read);
        }
    }
    for (uint32_t owner : scratch.activities) {
        if (std::find(cache.activities.begin(), cache.activities.end(), owner) == cache.activities.end()) {
            cache.activities.push_back(owner);
        }
    }
}

omni_status evaluateUnit(omni_instance *instance, RetainedSurface &surface, RenderUnit &unit,
                        omni_view view, uint64_t budget, omni_render_step_stats *stats,
                        char *error, size_t capacity) {
    lua_State *L = instance->thread;
    ScriptSourceScope origin(L, {instance->id, OMNI_VIEW_NONE, 0});
    omni_vm *vm = instance->vm;
    ViewOutput &scratch = surface.scratch;
    const uint64_t firstNewUnit = surface.nextUnit;
    clearMountInputs(L, surface);
    clearCache(L, scratch);
    lua_settop(L, 0);
    bool root = unit.id == 0;
    stats->kind = root ? OMNI_RENDER_ROOT : OMNI_RENDER_COMPONENT_VIEW;
    stats->unit_id = unit.id;
    stats->unit_epoch = unit.owner.epoch;
    stats->owner = unit.owner;
    unit.attempted = surface.pass;
    if (root) {
        lua_rawgetfield(L, LUA_GLOBALSINDEX, viewEntries[view]);
        if (!lua_isfunction(L, -1)) {
            copyMessage(missingEntries[view], error, capacity);
            unit.failure = OMNI_ERR_RUNTIME;
            lua_settop(L, 0);
            return OMNI_ERR_RUNTIME;
        }
        lua_getref(L, instance->ctxRef);
    } else {
        lua_getref(L, vm->package.componentRenderRef);
        lua_getref(L, unit.functionRef);
        lua_getref(L, unit.contextRef);
    }
    struct EncodingScope {
        omni_instance *instance;
        ~EncodingScope() {
            instance->encoding = nullptr;
            instance->retaining = nullptr;
            instance->componentContextIndex = 0;
            instance->vm->problems.origin = {};
        }
    } encoding{instance};
    const ProblemOrigin evaluated{unit.owner.owner, instance->id, fnv1a(unit.name.data(), unit.name.size()) * 31 + view + 1};
    vm->problems.origin = evaluated;
    vm->problems.evaluated.clear();
    instance->deps = 0;
    instance->encoding = &scratch;
    instance->retaining = &surface;
    omni_status status;
    {
        ComponentOwnerScope owner(L, vm->package, root ? 0 : 3);
        CallScope scope(vm, budget);
        status = finish(vm, L, lua_pcall(L, root ? 1 : 2, 1, 0), error, capacity);
        if (status == OMNI_OK) {
            if (!root && lua_isnil(L, 1)) {
                lua_settop(L, 0);
            } else {
                uint64_t started = threadCPU();
                lua_getref(L, vm->package.encodeRef);
                lua_insert(L, 1);
                captureCount(vm, &omni_capture_stats::tree_encodes);
                status = finish(vm, L, lua_pcall(L, 1, 0, 0), error, capacity);
                stats->render.encode_cpu_ns = threadCPU() - started;
            }
        }
    }
    stats->render.cpu_ns = vm->lastCallCPU;
    stats->render.deps = instance->deps;
    status = enforceBudget(vm, status, error, capacity);
    stats->unit_status = status;
    unit.dirty = false;
    scratch.deps = instance->deps;
    std::unordered_map<uint64_t, int> reachable;
    if (status == OMNI_OK) {
        size_t retainedNodes = 0;
        std::array<uint64_t, maximumDepth + 1> path{};
        size_t expanded = 0;
        const ViewOutput &rootCache = root ? scratch : surface.root.cache;
        if (!measureRetained(L, surface, rootCache, unit, scratch, reachable, path, 0, retainedNodes)
            || !measureExpanded(surface, rootCache, 0, rootCache.nodes.size(), 0, expanded, &unit, &scratch)) {
            copyMessage("retained component composition exceeds its bounds, contains a cycle, or repeats an id/view with conflicting offers", error, capacity);
            status = OMNI_ERR_RUNTIME;
            stats->unit_status = status;
        }
    }
    vm->problems.drop([&](const ProblemOrigin &origin) { return origin == evaluated; });
    if (status == OMNI_OK) {
        if (unit.failure != OMNI_OK) { surface.forcePublish = true; }
        unit.failure = OMNI_OK;
        unit.failing = false;
        setProblems(L, unit, std::move(vm->problems.evaluated));
        for (MountInput &input : surface.pendingInputs) {
            if (reachable.find(input.unit) == reachable.end()) { continue; }
            RenderUnit &mounted = *surface.units.at(input.unit);
            bool equal = false;
            if (mounted.contextRef != LUA_NOREF) {
                lua_getref(L, mounted.contextRef);
                lua_rawgetfield(L, -1, "view");
                lua_getref(L, input.contextRef);
                lua_rawgetfield(L, -1, "view");
                equal = sameInput(L, lua_gettop(L) - 2, lua_gettop(L), 0);
                lua_pop(L, 4);
            }
            if (equal) { continue; }
            lua_unref(L, mounted.functionRef);
            lua_unref(L, mounted.contextRef);
            mounted.functionRef = std::exchange(input.functionRef, LUA_NOREF);
            mounted.contextRef = std::exchange(input.contextRef, LUA_NOREF);
            mounted.dirty = true;
        }
        clearMountInputs(L, surface);
        scratch.ready = true;
        bool equal = unit.cache.ready && unit.cache.nodes.size() == scratch.nodes.size()
            && std::memcmp(unit.cache.nodes.data(), scratch.nodes.data(), scratch.nodes.size() * sizeof(omni_wire_node)) == 0;
        unit.actionDirty = true;
        unit.actionChanged = unit.actionChanged || !equal;
        clearCache(L, unit.cache);
        std::swap(unit.cache, scratch);
        surface.assemble = true;
    } else {
        unit.failure = status;
        clearMountInputs(L, surface);
        for (auto entry = surface.units.begin(); entry != surface.units.end();) {
            if (entry->first >= firstNewUnit) {
                clearUnit(L, *entry->second, &surface);
                entry = surface.units.erase(entry);
            } else {
                ++entry;
            }
        }
        mergeFailureDependencies(unit.cache, scratch, instance->deps);
        clearCache(L, scratch);
        if (!root && status != OMNI_ERR_MEMORY && status != OMNI_ERR_INTERNAL) {
            lua_getref(L, unit.contextRef);
            lua_pushstring(L, error != nullptr && capacity > 0 ? error : "component unit failed");
            std::string problem = reportComponentFailure(L, vm->package, 1, 2);
            if (!std::exchange(unit.failing, true)) {
                vm->problems.evaluated.push_back(std::move(problem));
                setProblems(L, unit, std::move(vm->problems.evaluated));
            }
            status = OMNI_OK;
        }
    }
    lua_settop(L, 0);
    return status;
}

RenderUnit *dirtyMountedUnit(RetainedSurface &surface, const ViewOutput &cache, size_t depth) {
    if (depth > maximumDepth) { return nullptr; }
    for (const UnitMount &mount : cache.mounts) {
        auto found = surface.units.find(mount.unit);
        if (found == surface.units.end()) { continue; }
        RenderUnit &unit = *found->second;
        if (!unit.live) { continue; }
        unit.visited = surface.pass;
        if (unit.dirty && unit.attempted != surface.pass) { return &unit; }
        if (RenderUnit *child = dirtyMountedUnit(surface, unit.cache, depth + 1)) { return child; }
    }
    return nullptr;
}

void invalidateActivityReaders(omni_instance *instance, uint32_t owner) {
    auto dirty = [owner](RenderUnit &unit) {
        if (std::find(unit.cache.activities.begin(), unit.cache.activities.end(), owner) != unit.cache.activities.end()) {
            unit.dirty = true;
        }
    };
    for (RetainedSurface &surface : instance->retained) {
        dirty(surface.root);
        for (auto &entry : surface.units) { dirty(*entry.second); }
    }
    for (auto &entry : instance->activities) { dirty(*entry.second); }
}

omni_status discoverActivities(omni_instance *instance, uint64_t budget, omni_render_step_stats *stats,
                               char *error, size_t capacity) {
    omni_vm *vm = instance->vm;
    lua_State *L = instance->thread;
    lua_settop(L, 0);
    lua_getref(L, vm->package.componentActivitiesRef);
    lua_getref(L, instance->ctxRef);
    stats->kind = OMNI_RENDER_ACTIVITY;
    omni_status status;
    {
        CallScope scope(vm, budget);
        status = finish(vm, L, lua_pcall(L, 1, 1, 0), error, capacity);
    }
    stats->render.cpu_ns = vm->lastCallCPU;
    status = enforceBudget(vm, status, error, capacity);
    stats->unit_status = status;
    if (status != OMNI_OK) { lua_settop(L, 0); return status; }
    std::array<bool, 65> present{};
    int count = lua_objlen(L, 1);
    for (int index = 1; index <= count; index++) {
        lua_rawgeti(L, 1, index);
        lua_rawgeti(L, -1, 2);
        int context = lua_gettop(L);
        omni_owner_token owner;
        {
            ComponentOwnerScope scope(L, vm->package, context);
            owner = scriptOwner(L);
        }
        if (owner.owner == 0 || owner.owner >= present.size()) {
            lua_settop(L, 0);
            return OMNI_ERR_INTERNAL;
        }
        present[owner.owner] = true;
        auto found = instance->activities.find(owner.owner);
        if (found != instance->activities.end() && !sameOwner(found->second->owner, owner)) {
            clearUnit(L, *found->second);
            instance->activities.erase(found);
            found = instance->activities.end();
        }
        if (found == instance->activities.end()) {
            auto created = std::make_unique<RenderUnit>();
            created->id = owner.owner;
            created->owner = owner;
            created->contextRef = lua_ref(L, context);
            lua_rawgeti(L, context - 1, 1);
            created->functionRef = lua_ref(L, -1);
            lua_pop(L, 1);
            instance->activities.emplace(owner.owner, std::move(created));
        }
        lua_pop(L, 2);
    }
    for (auto entry = instance->activities.begin(); entry != instance->activities.end();) {
        if (!present[entry->first]) {
            invalidateActivityReaders(instance, entry->first);
            clearUnit(L, *entry->second);
            entry = instance->activities.erase(entry);
        } else { ++entry; }
    }
    instance->activityRevision = vm->package.componentRevision;
    lua_settop(L, 0);
    return OMNI_OK;
}

omni_status evaluateActivity(omni_instance *instance, RenderUnit &unit, uint64_t budget,
                             omni_render_step_stats *stats, char *error, size_t capacity) {
    omni_vm *vm = instance->vm;
    lua_State *L = instance->thread;
    ScriptSourceScope origin(L, {instance->id, OMNI_VIEW_NONE, 0});
    ViewOutput scratch;
    struct ActivityScope {
        omni_instance *instance;
        ViewOutput &scratch;
        ~ActivityScope() {
            instance->encoding = nullptr;
            instance->activityEvaluating = 0;
            clearCache(instance->thread, scratch);
        }
    } activity{instance, scratch};
    lua_settop(L, 0);
    lua_getref(L, unit.functionRef);
    lua_getref(L, unit.contextRef);
    instance->deps = 0;
    instance->encoding = &scratch;
    instance->activityEvaluating = unit.owner.owner;
    stats->kind = OMNI_RENDER_ACTIVITY;
    stats->unit_id = unit.id;
    stats->owner = unit.owner;
    stats->unit_epoch = unit.owner.epoch;
    unit.dirty = false;
    omni_status status;
    {
        ComponentOwnerScope owner(L, vm->package, 2);
        CallScope scope(vm, budget);
        status = finish(vm, L, lua_pcall(L, 1, 1, 0), error, capacity);
        if (status == OMNI_OK) {
            lua_pushcfunction(L, componentProps, "activity value");
            lua_insert(L, 1);
            status = finish(vm, L, lua_pcall(L, 1, 1, 0), error, capacity);
        }
    }
    stats->render.cpu_ns = vm->lastCallCPU;
    stats->render.deps = instance->deps;
    status = enforceBudget(vm, status, error, capacity);
    stats->unit_status = status;
    if (status == OMNI_OK) {
        bool equal = false;
        if (unit.cache.ready) {
            lua_getref(L, unit.valueRef);
            equal = sameInput(L, 1, lua_gettop(L), 0);
            lua_pop(L, 1);
        }
        int value = lua_ref(L, 1);
        lua_unref(L, unit.valueRef);
        unit.valueRef = value;
        unit.failing = false;
        setProblems(L, unit, {});
        scratch.deps = instance->deps;
        scratch.ready = true;
        clearCache(L, unit.cache);
        std::swap(unit.cache, scratch);
        if (!equal) { invalidateActivityReaders(instance, unit.owner.owner); }
    } else {
        unit.attempted = instance->activityPass;
        mergeFailureDependencies(unit.cache, scratch, instance->deps);
        if (status != OMNI_ERR_MEMORY && status != OMNI_ERR_INTERNAL) {
            lua_settop(L, 0);
            lua_getref(L, unit.contextRef);
            lua_pushstring(L, error != nullptr && capacity > 0 ? error : "component activity failed");
            std::string problem = reportComponentFailure(L, vm->package, 1, 2);
            if (!std::exchange(unit.failing, true)) { setProblems(L, unit, {std::move(problem)}); }
            unit.dirty = false;
            status = OMNI_OK;
        }
    }
    lua_settop(L, 0);
    return status;
}

uint64_t activityDependencies(const omni_instance *instance, uint32_t owner, std::array<bool, 65> &seen) {
    if (owner >= seen.size() || seen[owner]) { return 0; }
    seen[owner] = true;
    auto found = instance->activities.find(owner);
    if (found == instance->activities.end()) { return 0; }
    const ViewOutput &cache = found->second->cache;
    uint64_t deps = cache.deps;
    for (uint32_t child : cache.activities) { deps |= activityDependencies(instance, child, seen); }
    return deps;
}

template <typename Visitor>
void visitActiveCaches(const RetainedSurface &surface, const ViewOutput &cache, Visitor &visit, size_t depth = 0) {
    if (depth > maximumDepth) { return; }
    visit(cache);
    for (const UnitMount &mount : cache.mounts) {
        auto found = surface.units.find(mount.unit);
        if (found != surface.units.end() && found->second->live) {
            visitActiveCaches(surface, found->second->cache, visit, depth + 1);
        }
    }
}

uint64_t backgroundDependencies(const omni_instance *instance) {
    std::array<bool, 65> seen{};
    uint64_t result = 0;
    auto add = [&](const ViewOutput &cache) {
        for (uint32_t owner : cache.activities) { result |= activityDependencies(instance, owner, seen); }
    };
    for (const RetainedSurface &surface : instance->retained) {
        visitActiveCaches(surface, surface.root.cache, add);
    }
    return result;
}

void finishUpdate(omni_instance *instance, RetainedSurface &surface, omni_render_step_stats *stats) {
    surface.active = false;
    stats->done = true;
    stats->render.deps = 0;
    auto add = [&](const ViewOutput &cache) { stats->render.deps |= cache.deps; };
    visitActiveCaches(surface, surface.root.cache, add);
    stats->background_deps = backgroundDependencies(instance);
}

void publishUnitActions(lua_State *L, RetainedSurface &surface, RenderUnit &unit, ShellPackage &package) {
    if (!unit.actionDirty) { return; }
    uint32_t count = 0;
    if (unit.cache.actionsRef != LUA_NOREF) {
        lua_getref(L, unit.cache.actionsRef);
        count = static_cast<uint32_t>(lua_objlen(L, -1));
        lua_pop(L, 1);
    }
    ActionPublication &current = unit.actions.front();
    if (unit.actionChanged || current.count != count) {
        ActionPublication &oldest = unit.actions.back();
        surface.actions.erase(oldest.first);
        lua_unref(L, oldest.ref);
        std::move_backward(unit.actions.begin(), unit.actions.end() - 1, unit.actions.end());
        current = ActionPublication{};
        if (count != 0) {
            current.first = package.nextAction;
            current.count = count;
            package.nextAction += count;
            surface.actions.emplace(current.first, &unit);
        }
    } else {
        lua_unref(L, current.ref);
    }
    current.ref = unit.cache.actionsRef;
    unit.cache.actionsRef = LUA_NOREF;
    unit.actionDirty = false;
    unit.actionChanged = false;
}

template <typename Node>
auto nodeActions(Node &node) {
    return std::array{&node.action, &node.secondary_action, &node.scroll_action, &node.hover_action,
            &node.press_action, &node.gesture_action, &node.key_action, &node.outside_press_action,
            &node.input_commit_action, &node.input_cancel_action, &node.input_focus_action,
            &node.resource_drop_action, &node.resource_hover_action, &node.resource_drag_ref, &node.resource_drag_action};
}

bool reserveUnitActions(lua_State *L, const RenderUnit &unit, uint64_t &required) {
    uint32_t count = unit.actions.front().count;
    if (unit.actionDirty) {
        count = 0;
        if (unit.cache.actionsRef != LUA_NOREF) {
            lua_getref(L, unit.cache.actionsRef);
            count = static_cast<uint32_t>(lua_objlen(L, -1));
            lua_pop(L, 1);
        }
        if (unit.actionChanged || unit.actions.front().count != count) { required += count; }
    }
    for (const omni_wire_node &node : unit.cache.nodes) {
        for (const uint32_t *action : nodeActions(node)) {
            if ((*action & OMNI_ACTION_HANDLER) != 0 && ((*action & ~OMNI_ACTION_HANDLER) == 0 || (*action & ~OMNI_ACTION_HANDLER) > count)) {
                return false;
            }
        }
    }
    return true;
}

const char *validatePresentation(omni_wire_node &node, const InternTable &strings,
                                 const std::array<uint64_t, maximumDepth + 1> &ancestors, size_t depth,
                                 bool decorative, bool effected) {
    if (node.kind == 11 && effected) { return "effect subtrees cannot contain glass bodies"; }
    decorative = decorative || (node.behavior_flags & OMNI_NODE_BEHAVIOR_DECORATIVE) != 0;
    if (decorative) {
        bool input = node.kind == 8 || node.kind == 10 || node.action != 0 || node.secondary_action != 0
            || node.scroll_action != 0 || node.hover_action != 0 || node.press_action != 0 || node.gesture_action != 0
            || node.key_action != 0 || node.outside_press_action != 0 || node.keys != 0 || node.gesture_axis != 0
            || node.input_flags != 0 || node.input_commit_action != 0 || node.input_cancel_action != 0
            || node.input_focus_action != 0 || node.resource_drop_action != 0 || node.resource_hover_action != 0
            || node.resource_accepts != 0 || node.resource_drag_ref != 0 || node.resource_drag_action != 0
            || node.target != 0 || node.help != 0 || node.hover != 0 || node.hover_role != 0
            || node.hover_scale != 0 || node.hover_opacity >= 0 || node.hover_material != 0
            || node.press_opacity >= 0 || node.manipulation_commit != 0 || node.manipulation_follow != 0
            || (node.behavior_flags & 0x18u) != 0
            || (node.flags & (OMNI_NODE_OPENS_POPOUT | OMNI_NODE_MENU | OMNI_NODE_PREVIEW
                              | OMNI_NODE_DRAG | OMNI_NODE_DROP | OMNI_NODE_SCROLL)) != 0;
        if (input) { return "decorative subtrees cannot contain handlers, inputs or interactive properties"; }
        node.behavior_flags |= OMNI_NODE_BEHAVIOR_DECORATIVE;
    }
    if (node.manipulation_commit != 0 && node.key == 0) { return "manipulationCommit requires a stable target key"; }
    if (node.manipulation_follow != 0 && node.key == 0) { return "manipulationFollow requires a stable target key"; }
    if (node.effect_ref != 0) {
        if (node.kind != 0 || node.axis != 2 || (node.options & OMNI_NODE_OPTION_MASK) != 0) {
            return "effect is only supported on an unmasked ui.stack";
        }
        if (effected) { return "effect subtrees cannot contain nested effects"; }
        effected = true;
    }
    if (effected && ((node.flags & OMNI_NODE_MATERIAL_MASK) != 0 || node.hover_material != 0)) {
        return "effect subtrees cannot contain materials; place the material on an ancestor outside the effect";
    }
    uint32_t reference = node.gesture_track;
    if (reference != 0) {
        if (reference >= strings.offsets.size()) { return "invalid gesture.track reference"; }
        const char *start = strings.arena.data() + strings.offsets[reference];
        size_t length = strings.lengths[reference];
        if (length >= 6 && std::memcmp(start, "manip:", 6) == 0) {
            const char *end = start + length;
            const char *modeEnd = static_cast<const char *>(std::memchr(start + 6, ':', length - 6));
            if (modeEnd == nullptr) { return "invalid manipulation target reference"; }
            const char *keyEnd = static_cast<const char *>(std::memchr(modeEnd + 1, ':', static_cast<size_t>(end - modeEnd - 1)));
            uint64_t target = 0;
            if (keyEnd == nullptr) { return "invalid manipulation target reference"; }
            auto parsed = std::from_chars(modeEnd + 1, keyEnd, target);
            if (parsed.ec != std::errc{} || parsed.ptr != keyEnd || target == 0) { return "invalid manipulation target reference"; }
            bool found = false;
            for (size_t ancestor = depth; ancestor > 0; ancestor--) {
                if (ancestors[ancestor - 1] == target) { found = true; break; }
            }
            if (!found) { return "gesture.track.target must name a stable ancestor on the same surface"; }
        }
    }
    return nullptr;
}

std::string_view recipeText(const InternTable &strings, uint32_t reference) {
    if (reference == 0 || reference >= strings.lengths.size()) { return {}; }
    return {strings.arena.data() + strings.offsets[reference], strings.lengths[reference]};
}

uint64_t recipeReference(std::string_view recipe, std::string_view marker) {
    size_t position = recipe.find(marker);
    if (position == std::string_view::npos) { return 0; }
    position += marker.size();
    uint64_t value = 0;
    const char *first = recipe.data() + position;
    const char *last = recipe.data() + recipe.size();
    auto parsed = std::from_chars(first, last, value);
    return parsed.ec == std::errc{} && parsed.ptr != first && (parsed.ptr == last || *parsed.ptr == ':' || *parsed.ptr == '|') ? value : 0;
}

const char *validateGlassBindings(const std::vector<omni_wire_node> &nodes, const InternTable &strings,
                                 const std::vector<omni_wire_node> &previous) {
    bool bound = std::any_of(nodes.begin(), nodes.end(), [&](const omni_wire_node &node) {
        auto morph = recipeText(strings, node.morph);
        return node.shape_follow != 0 || morph.find("|source:") != std::string_view::npos
            || morph.find("|trigger:") != std::string_view::npos || morph.find("|track:") != std::string_view::npos;
    });
    if (!bound) { return nullptr; }
    std::unordered_set<size_t> targetNodes;
    std::unordered_set<uint64_t> resizeTargets;
    std::array<size_t, maximumDepth + 1> ancestors{};
    size_t depth = 0;
    for (size_t index = 0; index < nodes.size(); index++) {
        const auto &node = nodes[index];
        while (depth > 0 && nodes[ancestors[depth - 1]].subtree_end <= static_cast<int32_t>(index)) { depth--; }
        auto gesture = recipeText(strings, node.gesture_track);
        if (gesture.substr(0, 6) == "manip:") {
            size_t mode = gesture.find(':', 6);
            if (mode != std::string_view::npos) {
                uint64_t target = recipeReference(gesture.substr(mode + 1), "");
                for (size_t level = depth; target != 0 && level > 0; level--) {
                    size_t candidate = ancestors[level - 1];
                    if (nodes[candidate].key == target) {
                        if (level > 1 && nodes[ancestors[level - 2]].axis == 2
                            && (nodes[candidate].behavior_flags & OMNI_NODE_BEHAVIOR_DECORATIVE) == 0
                            && nodes[candidate].rotate == 0) {
                            targetNodes.insert(candidate);
                            if (gesture.substr(6, mode - 6) == "resize") { resizeTargets.insert(target); }
                        }
                        break;
                    }
                }
            }
        }
        ancestors[depth++] = index;
    }
    std::unordered_map<uint64_t, size_t> targets;
    for (size_t index : targetNodes) { targets[nodes[index].key]++; }
    auto uniqueTarget = [&](uint64_t key) {
        auto found = targets.find(key);
        return found != targets.end() && found->second == 1;
    };
    auto uniqueNode = [&](uint64_t key, bool shape) {
        return std::count_if(nodes.begin(), nodes.end(), [&](const omni_wire_node &node) {
            return node.key == key && (!shape || node.kind == 12);
        }) == 1;
    };
    for (const auto &node : nodes) {
        if (node.shape_follow != 0 && !uniqueTarget(node.shape_follow)) {
            return "ui.shape.follow must name a unique manipulation target";
        }
        auto morph = recipeText(strings, node.morph);
        if (morph.find("|source:") != std::string_view::npos) {
            if (node.shape_follow != 0) { return "morph.source cannot be combined with ui.shape.follow"; }
            if (morph.find("|trigger:") != std::string_view::npos) {
                return "morph.source cannot be combined with morph.trigger";
            }
            uint64_t target = recipeReference(morph, "|source:");
            if (target == 0 || !uniqueTarget(target)) {
                return "morph.source must name a unique manipulation target";
            }
            if (resizeTargets.find(target) != resizeTargets.end()) { return "morph.source cannot bind a resize target"; }
        }
        if (morph.find("|track:") != std::string_view::npos) {
            uint64_t shape = recipeReference(morph, "|track:");
            if (node.kind != 9 || (node.behavior_flags & OMNI_NODE_BEHAVIOR_DECORATIVE) == 0
                || (node.options & OMNI_NODE_OPTION_MASK) != 0) {
                return "morph.track requires a decorative unmasked ui.path";
            }
            if (shape == 0 || !uniqueNode(shape, true)) { return "morph.track must name a unique ui.shape"; }
            const auto target = std::find_if(nodes.begin(), nodes.end(), [&](const omni_wire_node &candidate) {
                return candidate.key == shape && candidate.kind == 12;
            });
            if ((target->behavior_flags & 6) != 0) { return "morph.track requires a rectangular ui.shape"; }
            if (target->morph == 0 && target->reveal == 0) { return "morph.track requires a shape with morph or reveal"; }
        }
        if (morph.find("|trigger:") != std::string_view::npos) {
            uint64_t shape = recipeReference(morph, "|trigger:");
            const auto current = std::count_if(nodes.begin(), nodes.end(), [&](const omni_wire_node &value) {
                return value.key == shape && value.kind == 12;
            });
            const bool outgoing = std::count_if(previous.begin(), previous.end(), [&](const omni_wire_node &value) {
                return value.key == shape && value.kind == 12;
            }) == 1;
            const bool retained = node.key != 0 && uniqueNode(node.key, true)
                && std::count_if(previous.begin(), previous.end(), [&](const omni_wire_node &value) {
                    return value.key == node.key && value.kind == 12
                        && recipeReference(recipeText(strings, value.morph), "|trigger:") == shape;
                }) == 1;
            if (shape == 0 || current > 1 || (current == 0 && !outgoing && !retained)) {
                return "morph.trigger must name a unique ui.shape or retain its published binding";
            }
            if (node.key == shape) { return "morph.trigger cannot refer to itself"; }
            if (morph.find("|triggerContact:1") != std::string_view::npos) {
                const auto &candidates = current == 1 ? nodes : previous;
                const auto source = std::find_if(candidates.begin(), candidates.end(), [&](const omni_wire_node &value) {
                    return value.key == shape && value.kind == 12;
                });
                const bool publishedContact = retained && std::any_of(previous.begin(), previous.end(), [&](const omni_wire_node &value) {
                    return value.key == node.key && value.kind == 12
                        && recipeText(strings, value.morph).find("|triggerContact:1") != std::string_view::npos;
                });
                if (source == candidates.end() ? !publishedContact
                    : recipeText(strings, source->morph).find("|sourceContact:1") == std::string_view::npos) {
                    return "morph.trigger.contact requires a source shape with morph.source.contact";
                }
            }
        }
    }
    return nullptr;
}

const char *validateTreeStructure(std::vector<omni_wire_node> &nodes, size_t start, size_t end,
                                  size_t &followCount, const InternTable &strings, bool glassParent = false, bool revealed = false) {
    size_t shapes = 0;
    for (size_t index = start; index < end;) {
        omni_wire_node &node = nodes[index];
        size_t next = static_cast<size_t>(node.subtree_end);
        if (node.manipulation_follow != 0 && ++followCount > 24) {
            return "at most 24 manipulationFollow targets per widget tree";
        }
        if (node.reveal != 0 && node.kind != 12 && (node.kind != 0 || node.axis != 2 || (node.options & OMNI_NODE_OPTION_MASK) != 0)) {
            return "reveal is only supported on an unmasked ui.stack or ui.shape";
        }
        if (node.morph != 0) {
            auto recipe = recipeText(strings, node.morph);
            if (recipe.find("|beat:1") != std::string_view::npos && node.reveal == 0) {
                return "morph.trigger.beat requires the shape's own reveal";
            }
            bool independent = recipe.find("|track:") != std::string_view::npos ||
                (node.kind == 12 && (node.reveal != 0 || recipe.find("|edges:") != std::string_view::npos
                || recipe.find("|source:") != std::string_view::npos || recipe.find("|trigger:") != std::string_view::npos));
            if (!revealed && !independent) { return "morph requires a reveal ancestor or a shape track source"; }
            if (node.appear != 0 || node.exit != 0) { return "morph cannot be combined with appear or exit"; }
        }
        if (glassParent) {
            if (node.kind != 12) { return "ui.glass accepts only direct ui.shape children"; }
            if (++shapes > OMNI_GLASS_SHAPE_LIMIT) { return "ui.glass supports at most 64 shapes"; }
            if ((node.behavior_flags & 6) == 4 && shapes != 1) { return "a frame shape must be the first shape in its glass body"; }
        }
        if (node.kind == 12) {
            if (!glassParent) { return "ui.shape must be a direct child of ui.glass"; }
            if (next != index + 1) { return "ui.shape does not accept children"; }
            if ((node.behavior_flags & 6) == 6) { return "invalid glass shape variant"; }
            node.appear = 0;
            node.exit = 0;
        } else {
            if (const char *failure = validateTreeStructure(nodes, index + 1, next, followCount, strings, node.kind == 11,
                                                           revealed || node.reveal != 0)) { return failure; }
        }
        index = next;
    }
    return nullptr;
}


bool assembleNodes(RetainedSurface &surface, const ViewOutput &cache, size_t start, size_t end,
                   size_t depth, ViewOutput &output, uint64_t &deps, const InternTable &strings,
                   std::array<uint64_t, maximumDepth + 1> &ancestors, const char *&failure,
                   bool decorative = false, bool effected = false) {
    deps |= cache.deps;
    if (start == end) { return true; }
    if (depth > maximumDepth) { return false; }
    uint32_t empty = 0;
    for (size_t index = start; index < end;) {
        auto mount = std::lower_bound(cache.mounts.begin(), cache.mounts.end(), index,
                                     [](const UnitMount &value, size_t offset) { return value.offset < offset; });
        if (mount != cache.mounts.end() && mount->offset == index) {
            auto found = surface.units.find(mount->unit);
            if (found == surface.units.end()) { return false; }
            RenderUnit &unit = *found->second;
            empty += emptyPlaces(cache.nodes[index]);
            if (!unit.live) { empty++; index++; continue; }
            unit.visited = surface.pass;
            size_t first = output.nodes.size();
            if (!assembleNodes(surface, unit.cache, 0, unit.cache.nodes.size(), depth, output, deps,
                               strings, ancestors, failure, decorative, effected)) { return false; }
            if (first < output.nodes.size()) {
                setEmptyPlaces(output.nodes[first], empty);
                empty = 0;
            } else {
                empty++;
            }
            if (first < output.nodes.size() && (output.nodes[first].options & OMNI_NODE_OPTION_MASK) == 0) {
                if (output.nodes[first].appear == 0) { output.nodes[first].appear = cache.nodes[index].appear; }
                if (output.nodes[first].exit == 0) { output.nodes[first].exit = cache.nodes[index].exit; }
            }
            index++;
            continue;
        }
        if (output.nodes.size() >= maximumNodes) { return false; }
        omni_wire_node node = cache.nodes[index];
        size_t next = static_cast<size_t>(node.subtree_end);
        if (next <= index || next > end) { return false; }
        failure = validatePresentation(node, strings, ancestors, depth, decorative, effected);
        if (failure != nullptr) { return false; }
        size_t target = output.nodes.size();
        setEmptyPlaces(node, empty + emptyPlaces(node));
        empty = 0;
        output.nodes.push_back(node);
        ancestors[depth] = node.key;
        if (!assembleNodes(surface, cache, index + 1, next, depth + 1, output, deps,
                           strings, ancestors, failure,
                           (node.behavior_flags & OMNI_NODE_BEHAVIOR_DECORATIVE) != 0,
                           effected || node.effect_ref != 0)) { return false; }
        output.nodes[target].subtree_end = static_cast<int32_t>(output.nodes.size());
        index = next;
    }
    return true;
}

void bindAssembledActions(RetainedSurface &surface, const RenderUnit &owner, const ViewOutput &cache,
                          size_t start, size_t end, std::vector<omni_wire_node> &nodes, size_t &offset) {
    for (size_t index = start; index < end;) {
        auto mount = std::lower_bound(cache.mounts.begin(), cache.mounts.end(), index,
                                     [](const UnitMount &value, size_t location) { return value.offset < location; });
        if (mount != cache.mounts.end() && mount->offset == index) {
            const RenderUnit &unit = *surface.units.at(mount->unit);
            if (unit.live) { bindAssembledActions(surface, unit, unit.cache, 0, unit.cache.nodes.size(), nodes, offset); }
            index++;
            continue;
        }
        for (uint32_t *action : nodeActions(nodes[offset++])) {
            if ((*action & OMNI_ACTION_HANDLER) != 0) {
                *action = OMNI_ACTION_HANDLER | (owner.actions.front().first + (*action & ~OMNI_ACTION_HANDLER) - 1);
            }
        }
        size_t next = static_cast<size_t>(cache.nodes[index].subtree_end);
        bindAssembledActions(surface, owner, cache, index + 1, next, nodes, offset);
        index = next;
    }
}

void markMountedUnits(RetainedSurface &surface, const ViewOutput &cache) {
    for (const UnitMount &mount : cache.mounts) {
        RenderUnit &unit = *surface.units.at(mount.unit);
        if (unit.visited == surface.pass) { continue; }
        unit.visited = surface.pass;
        markMountedUnits(surface, unit.cache);
    }
}

omni_status assembleSurface(omni_instance *instance, RetainedSurface &surface, omni_view view,
                            omni_render_step_stats *stats, char *error, size_t capacity) {
    lua_State *L = instance->thread;
    lua_settop(L, 0);
    size_t expanded = 0;
    if (!measureExpanded(surface, surface.root.cache, 0, surface.root.cache.nodes.size(), 0, expanded)) {
        surface.forcePublish = true;
        copyMessage("retained component composition exceeds the expanded surface tree bounds", error, capacity);
        return OMNI_ERR_RUNTIME;
    }
    ViewOutput &output = instance->views[view];
    ViewOutput &candidate = surface.scratch;
    clearCache(L, candidate);
    candidate.nodes.reserve(expanded);
    uint64_t deps = 0;
    for (auto &entry : surface.units) { entry.second->visited = 0; }
    std::array<uint64_t, maximumDepth + 1> ancestors{};
    const char *failure = nullptr;
    if (!assembleNodes(surface, surface.root.cache, 0, surface.root.cache.nodes.size(), 0, candidate, deps,
                       instance->vm->package.strings, ancestors, failure)) {
        surface.forcePublish = true;
        copyMessage(failure != nullptr ? failure : "retained component composition exceeds the surface tree bounds or contains a cycle", error, capacity);
        return OMNI_ERR_RUNTIME;
    }
    const InternTable &strings = instance->vm->package.strings;
    size_t followCount = 0;
    if (const char *bindingFailure = validateGlassBindings(candidate.nodes, strings, output.nodes)) {
        surface.forcePublish = true;
        copyMessage(bindingFailure, error, capacity);
        return OMNI_ERR_RUNTIME;
    }
    if (const char *treeFailure = validateTreeStructure(candidate.nodes, 0, candidate.nodes.size(), followCount, strings)) {
        surface.forcePublish = true;
        copyMessage(treeFailure, error, capacity);
        return OMNI_ERR_RUNTIME;
    }
    uint64_t required = 0;
    bool validActions = reserveUnitActions(L, surface.root, required);
    for (auto &entry : surface.units) {
        if (entry.second->visited == surface.pass) {
            validActions = reserveUnitActions(L, *entry.second, required) && validActions;
        }
    }
    if (!validActions) {
        surface.forcePublish = true;
        copyMessage("retained component composition contains an invalid action reference", error, capacity);
        return OMNI_ERR_RUNTIME;
    }
    if (uint64_t(instance->vm->package.nextAction) + required >= OMNI_ACTION_HANDLER) {
        surface.forcePublish = true;
        copyMessage("component action handle capacity exhausted", error, capacity);
        return OMNI_ERR_RUNTIME;
    }
    publishUnitActions(L, surface, surface.root, instance->vm->package);
    for (auto &entry : surface.units) {
        if (entry.second->visited == surface.pass) { publishUnitActions(L, surface, *entry.second, instance->vm->package); }
    }
    size_t offset = 0;
    bindAssembledActions(surface, surface.root, surface.root.cache, 0, surface.root.cache.nodes.size(), candidate.nodes, offset);
    output.nodes.swap(candidate.nodes);
    instance->deps = deps;
    output.deps = deps;
    output.ready = true;
    stats->kind = OMNI_RENDER_ASSEMBLE;
    stats->render.deps = deps;
    if (output.output.empty()) { instance->vm->problems.revision++; }
    publishOutput(instance, output, &stats->render, surface.forcePublish);
    for (auto &entry : surface.units) { entry.second->visited = 0; }
    markMountedUnits(surface, surface.root.cache);
    for (auto entry = surface.units.begin(); entry != surface.units.end();) {
        if (entry->second->visited != surface.pass) {
            clearUnit(L, *entry->second, &surface);
            entry = surface.units.erase(entry);
        } else {
            ++entry;
        }
    }
    surface.forcePublish = false;
    lua_settop(L, 0);
    surface.assemble = false;
    return OMNI_OK;
}



}

namespace omni_detail {

void recordResourceRead(lua_State *L, omni_owner_token owner, omni_resource_id id) {
    omni_instance *instance = scriptInstance(L);
    if (instance == nullptr || instance->encoding == nullptr) { return; }
    ResourceRead read{owner, id};
    auto &reads = instance->encoding->resources;
    if (std::none_of(reads.begin(), reads.end(), [&](const auto &value) { return sameResource(value, read); })) {
        reads.push_back(read);
    }
}

void invalidateResourceReaders(omni_vm *vm, omni_owner_token owner, omni_resource_id id) {
    ResourceRead read{owner, id};
    auto invalidate = [&](RenderUnit &unit) {
        if (unit.live && std::any_of(unit.cache.resources.begin(), unit.cache.resources.end(),
                                    [&](const auto &value) { return sameResource(value, read); })) {
            unit.dirty = true;
        }
    };
    for (omni_instance *instance : vm->package.instances) {
        if (instance == nullptr) { continue; }
        for (RetainedSurface &surface : instance->retained) {
            invalidate(surface.root);
            for (auto &entry : surface.units) { invalidate(*entry.second); }
        }
        for (auto &entry : instance->activities) { invalidate(*entry.second); }
    }
}

namespace {

static_assert(sizeof(omni_desktop_anchor) == 24);
static_assert(sizeof(omni_anchor_step) == 16);

struct AnchorSearch {
    const ViewOutput &published;
    omni_owner_token owner;
    uint64_t key;
    uint64_t unit;
    bool qualified;
    size_t offset = 0;
    size_t matches = 0;
    uint64_t foundUnit = 0;
    std::vector<omni_anchor_step> path;
    std::vector<omni_anchor_step> found;
};

bool findAnchorNodes(const RetainedSurface &surface, const RenderUnit &unit, const ViewOutput &cache,
                     size_t start, size_t end, size_t depth, uint32_t &child, AnchorSearch &search) {
    if (start == end) { return true; }
    if (depth > maximumDepth) { return false; }
    for (size_t index = start; index < end;) {
        auto mount = std::lower_bound(cache.mounts.begin(), cache.mounts.end(), index,
                                     [](const UnitMount &value, size_t offset) { return value.offset < offset; });
        if (mount != cache.mounts.end() && mount->offset == index) {
            auto found = surface.units.find(mount->unit);
            if (found == surface.units.end()) { return false; }
            if (found->second->live && !findAnchorNodes(surface, *found->second, found->second->cache,
                0, found->second->cache.nodes.size(), depth, child, search)) { return false; }
            index++;
            continue;
        }
        const omni_wire_node &node = cache.nodes[index];
        size_t next = static_cast<size_t>(node.subtree_end);
        if (next <= index || next > end || search.offset >= search.published.nodes.size()) { return false; }
        const omni_wire_node &published = search.published.nodes[search.offset++];
        if (node.key != published.key || node.kind != published.kind) { return false; }
        search.path.push_back({node.key, child++, node.kind});
        if (node.key == search.key && sameOwner(unit.owner, search.owner) && (!search.qualified || unit.id == search.unit)) {
            search.matches++;
            search.foundUnit = unit.id;
            search.found = search.path;
        }
        uint32_t nestedChild = 0;
        if (!findAnchorNodes(surface, unit, cache, index + 1, next, depth + 1, nestedChild, search)) { return false; }
        search.path.pop_back();
        if (static_cast<size_t>(published.subtree_end) != search.offset) { return false; }
        index = next;
    }
    return true;
}

bool locateAnchor(omni_instance *instance, omni_view view, omni_owner_token owner, uint64_t key,
                  bool qualified, uint64_t unit, std::vector<omni_anchor_step> &path, uint64_t &foundUnit,
                  std::string &error) {
    if (instance == nullptr || static_cast<unsigned>(view) >= viewCount) { error = "anchor_unavailable"; return false; }
    RetainedSurface &surface = instance->retained[view];
    const ViewOutput &published = instance->views[view];
    if (surface.active || surface.assemble || !published.ready || !surface.root.live) {
        error = "anchor_unavailable";
        return false;
    }
    AnchorSearch search{published, owner, key, unit, qualified, 0, 0, 0, {}, {}};
    search.path.reserve(maximumDepth + 1);
    uint32_t child = 0;
    if (!findAnchorNodes(surface, surface.root, surface.root.cache, 0, surface.root.cache.nodes.size(), 0, child, search)
        || search.offset != published.nodes.size() || search.matches == 0) {
        error = "anchor_unavailable";
        return false;
    }
    if (search.matches != 1) { error = "anchor_ambiguous"; return false; }
    path = std::move(search.found);
    foundUnit = search.foundUnit;
    return true;
}

}

bool desktopAnchor(omni_vm *vm, omni_owner_token owner, ScriptSource source, const char *key, size_t length,
                   omni_desktop_anchor &anchor, std::string &error) {
    if (source.surface == 0 || source.display == OMNI_NO_DISPLAY || static_cast<unsigned>(source.view) >= viewCount) {
        error = "source_surface_unavailable";
        return false;
    }
    omni_instance *instance = nullptr;
    for (omni_instance *candidate : vm->package.instances) {
        if (candidate != nullptr && candidate->id == source.display) { instance = candidate; break; }
    }
    uint64_t hash = fnv1a(key, length) & ~(3ull << 62);
    if (hash == 0) { hash = 1; }
    std::vector<omni_anchor_step> path;
    uint64_t unit = 0;
    if (!locateAnchor(instance, source.view, owner, hash, false, 0, path, unit, error)) { return false; }
    anchor = {vm->package.epoch, unit, hash};
    return true;
}

bool pushPublishedAction(omni_vm *vm, uint32_t display, omni_view view, uint32_t action,
                         lua_State *L, omni_owner_token &owner) {
    int top = lua_gettop(L);
    if (static_cast<unsigned>(view) >= viewCount || (action & OMNI_ACTION_HANDLER) == 0) { return false; }
    omni_instance *instance = nullptr;
    for (omni_instance *candidate : vm->package.instances) {
        if (candidate != nullptr && candidate->id == display) { instance = candidate; break; }
    }
    if (instance == nullptr) { return false; }
    RetainedSurface &surface = instance->retained[view];
    uint32_t handle = action & ~OMNI_ACTION_HANDLER;
    auto range = surface.actions.upper_bound(handle);
    if (range == surface.actions.begin()) { return false; }
    --range;
    int actionsRef = LUA_NOREF;
    uint32_t local = 0;
    for (const ActionPublication &publication : range->second->actions) {
        if (publication.first == range->first && handle - publication.first < publication.count) {
            actionsRef = publication.ref;
            local = handle - publication.first + 1;
            break;
        }
    }
    if (actionsRef == LUA_NOREF) { return false; }
    lua_getref(L, actionsRef);
    lua_rawgeti(L, -1, static_cast<int>(local));
    lua_remove(L, -2);
    bool component = lua_istable(L, -1);
    if (component) {
        lua_rawgeti(L, -1, 2);
        lua_getref(L, vm->package.componentOwnersRef);
        lua_rawgetfield(L, -2, "instance");
        lua_rawget(L, -2);
        bool alive = lua_toboolean(L, -1);
        lua_pop(L, 2);
        if (!alive) { lua_settop(L, top); return false; }
        lua_rawgeti(L, top + 1, 1);
        lua_replace(L, top + 1);
    } else {
        lua_getref(L, instance->ctxRef);
    }
    if (!lua_isfunction(L, top + 1)) { lua_settop(L, top); return false; }
    omni_owner_token previous = switchScriptOwner(L, component ? top + 2 : 0);
    owner = scriptOwner(L);
    restoreScriptOwner(L, previous);
    return true;
}

bool publishedDrag(omni_vm *vm, uint32_t display, omni_view view, uint32_t declaration, uint32_t action) {
    if (static_cast<unsigned>(view) >= viewCount || declaration == 0) { return false; }
    for (omni_instance *instance : vm->package.instances) {
        if (instance == nullptr || instance->id != display) { continue; }
        const ViewOutput &output = instance->views[view];
        if (!output.ready) { return false; }
        return std::any_of(output.nodes.begin(), output.nodes.end(), [&](const omni_wire_node &node) {
            return node.resource_drag_ref == declaration && node.resource_drag_action == action;
        });
    }
    return false;
}

void invalidateOwner(omni_vm *vm, omni_owner_token owner) {
    for (omni_instance *instance : vm->package.instances) {
        if (instance == nullptr) { continue; }
        for (RetainedSurface &surface : instance->retained) {
            if (owner.owner == 0) { surface.root.dirty = true; }
            for (auto &entry : surface.units) {
                if (sameOwner(entry.second->owner, owner)) { entry.second->dirty = true; }
            }
        }
        for (auto &entry : instance->activities) {
            if (sameOwner(entry.second->owner, owner)) { entry.second->dirty = true; }
        }
    }
}

void retireRenderOwner(omni_vm *vm, omni_owner_token owner) {
    vm->problems.drop([&](const ProblemOrigin &origin) { return origin.owner == owner.owner; });
    for (omni_instance *instance : vm->package.instances) {
        if (instance == nullptr) { continue; }
        for (RetainedSurface &surface : instance->retained) {
            for (auto &entry : surface.units) {
                RenderUnit &unit = *entry.second;
                if (!sameOwner(unit.owner, owner)) { continue; }
                for (ActionPublication &publication : unit.actions) {
                    surface.actions.erase(publication.first);
                    lua_unref(vm->thread, publication.ref);
                    publication = ActionPublication{};
                }
                unit.live = false;
                setProblems(vm->thread, unit, {});
                unit.dirty = false;
                unit.actionDirty = false;
            }
        }
        auto activity = instance->activities.find(owner.owner);
        if (activity != instance->activities.end() && sameOwner(activity->second->owner, owner)) {
            invalidateActivityReaders(instance, owner.owner);
            clearUnit(vm->thread, *activity->second);
            instance->activities.erase(activity);
        }
    }
    invalidateMetadata(vm);
}

int requireComponent(lua_State *L);

void installComponentHost(lua_State *L, ShellPackage &package) {
    for (int *ref : {&package.componentTreesRef, &package.componentOwnersRef}) {
        lua_newtable(L);
        lua_newtable(L);
        lua_pushliteral(L, "k");
        lua_setfield(L, -2, "__mode");
        lua_setmetatable(L, -2);
        *ref = lua_ref(L, -1);
        lua_pop(L, 1);
    }
    lua_newtable(L);
    lua_setreadonly(L, -1, true);
    package.componentListRef = lua_ref(L, -1);
    lua_pop(L, 1);
    lua_newtable(L);
    const std::pair<const char *, lua_CFunction> functions[] = {
        {"context", componentContext}, {"call", componentCall}, {"props", componentProps},
        {"mount", componentMount}, {"renderer", componentRenderer},
        {"activities", componentActivities}, {"activity", componentActivity},
        {"set", componentSet}, {"alive", componentAlive}, {"tag", componentTag}, {"message", componentMessage},
        {"report", componentReport},
        {"configure", componentConfigure}, {"reloader", componentReloader}, {"receiver", componentReceiver}, {"publish", componentPublish}, {"requireComponent", requireComponent},
    };
    for (const auto &[name, function] : functions) {
        lua_pushcfunction(L, function, name);
        lua_setfield(L, -2, name);
    }
    lua_setreadonly(L, -1, true);
    lua_setglobal(L, "_omniComponentHost");
}

void InternTable::rehash(size_t capacity) {
    std::vector<uint32_t> ids(capacity, 0);
    std::vector<uint64_t> hashes(capacity, 0);
    size_t mask = capacity - 1;
    for (size_t i = 0; i < slotIds.size(); i++) {
        if (slotIds[i] == 0) {
            continue;
        }
        size_t probe = slotHashes[i] & mask;
        while (ids[probe] != 0) {
            probe = (probe + 1) & mask;
        }
        ids[probe] = slotIds[i];
        hashes[probe] = slotHashes[i];
    }
    slotIds.swap(ids);
    slotHashes.swap(hashes);
}

uint32_t InternTable::intern(const char *s, size_t length, bool &added) {
    if (slotIds.empty()) {
        rehash(1024);
    }
    uint64_t hash = fnv1a(s, length);
    size_t mask = slotIds.size() - 1;
    size_t probe = hash & mask;
    while (uint32_t id = slotIds[probe]) {
        if (slotHashes[probe] == hash && lengths[id] == length && std::memcmp(arena.data() + offsets[id], s, length) == 0) {
            added = false;
            return id;
        }
        probe = (probe + 1) & mask;
    }
    uint32_t id = ++count;
    offsets.push_back(static_cast<uint32_t>(arena.size()));
    lengths.push_back(static_cast<uint32_t>(length));
    arena.insert(arena.end(), s, s + length);
    slotIds[probe] = id;
    slotHashes[probe] = hash;
    if (static_cast<size_t>(count) * 2 > slotIds.size()) {
        rehash(slotIds.size() * 2);
    }
    added = true;
    return id;
}

bool pushEncodedValue(lua_State *L, const uint8_t *bytes, size_t length, bool preserveNull, int depthLimit) {
    int top = lua_gettop(L);
    if (bytes == nullptr || length == 0) { return false; }
    ValueReader reader{bytes, bytes + length};
    if (pushValue(L, reader, 0, preserveNull, depthLimit) && reader.remaining() == 0) { return true; }
    lua_settop(L, top);
    return false;
}

bool scriptDisplayIsLive(omni_vm *vm, uint32_t display) {
    return resolveInstance(vm->package, display) != nullptr;
}

bool scriptIsWindowUIHandler(lua_State *L) {
    auto *instance = scriptInstance(L);
    if (instance == nullptr || !instance->handling || !instance->vm->inCall || isServiceCall(instance->vm)) { return false; }
    ScriptSource caller = scriptSource(L);
    ScriptSource active = scriptSource(instance->thread);
    return active.view == OMNI_VIEW_WINDOW && active.surface != 0 && active.display == instance->id
        && caller.display == active.display && caller.view == active.view && caller.surface == active.surface;
}

int16_t shellAtom(lua_State *, const char *s, size_t length) {
    return static_cast<int16_t>(nameIndex(atomNames, AtomCount, s, length));
}

int encodeEntry(lua_State *L) {
    auto *instance = scriptInstance(L);
    if (instance == nullptr || instance->encoding == nullptr) {
        luaL_error(L, "encode called outside a render");
    }
    ViewOutput &view = *instance->encoding;
    view.nodes.clear();
    view.mounts.clear();
    instance->actionCount = 0;
    if (!lua_istable(L, 1)) {
        luaL_error(L, "render must return a ui element");
    }
    lua_settop(L, 1);
    lua_pushnil(L);
    encodeNode(L, 1, instance, 0, true);
    int actions = lua_istable(L, actionsIndex) ? lua_ref(L, actionsIndex) : LUA_NOREF;
    lua_unref(L, view.actionsRef);
    view.actionsRef = actions;
    return 0;
}

int popoutAction(lua_State *L) {
    constexpr const char *message = "ui.popout() does nothing when a script calls it. Write onClick = ui.popout, "
        "or call omniwm.run(\"shell toggle <widget>\").";
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    uint64_t key = fnv1a("ui.popout", 9);
    ProblemOrigin origin = vm->problems.origin;
    if (origin.view == 0) { vm->problems.origin.owner = scriptOwner(L).owner; }
    if (vm->problems.isNew(key)) { vm->problems.add(key, message); }
    vm->problems.origin = origin;
    return 0;
}

constexpr size_t maximumRequests = 16;
constexpr size_t maximumLogLength = 512;
constexpr size_t maximumRequestLength = 16384;

void storeMessage(lua_State *L, omni_instance *instance, omni_message_kind kind, const char *text, size_t length) {
    bool stored = true;
    try {
        instance->messages[kind].emplace_back(text, length);
    } catch (...) {
        stored = false;
    }
    if (!stored) {
        luaL_error(L, "not enough memory");
    }
}

int runRequest(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    auto *instance = scriptInstance(L);
    bool asynchronous = isServiceCall(vm);
    if (!scriptOwnerIsLive(L) || (!asynchronous && (instance == nullptr || !instance->handling))) {
        luaL_error(L, "omniwm.run requires a handler or service callback");
    }
    size_t length = 0;
    const char *text = luaL_checklstring(L, 1, &length);
    if (length > maximumRequestLength) {
        luaL_error(L, "omniwm.run commands are limited to %d bytes", static_cast<int>(maximumRequestLength));
    }
    if (asynchronous) {
        queueServiceMessage(L, OMNI_MESSAGE_REQUEST, text, length);
    } else {
        if (instance->messages[OMNI_MESSAGE_REQUEST].size() >= maximumRequests) {
            luaL_error(L, "a click handler can run at most %d commands", static_cast<int>(maximumRequests));
        }
        storeMessage(L, instance, OMNI_MESSAGE_REQUEST, text, length);
    }
    return 0;
}

int invokeFlexCommand(lua_State *L) {
    auto *instance = scriptInstance(L);
    if (!instance || !instance->handling || !instance->flexCommandSink || isServiceCall(instance->vm)) {
        luaL_error(L, "omniwm.invokeFlexCommand requires a mouse click on an OmniShell surface that allows Flex commands");
    }
    if (lua_gettop(L) != 1 || lua_type(L, 1) != LUA_TSTRING) {
        luaL_error(L, "omniwm.invokeFlexCommand expects one command name");
    }
    size_t length = 0;
    const char *name = lua_tolstring(L, 1, &length);
    if (length > maximumRequestLength || !validFlexCommandName(name, length)) {
        luaL_error(L, "an exported Flex command needs a nonempty single-line UTF-8 name of at most %d bytes",
            static_cast<int>(maximumRequestLength));
    }
    const auto &sink = *instance->flexCommandSink;
    switch (sink.stage(sink.context, reinterpret_cast<const uint8_t *>(name), length)) {
    case OMNI_FLEX_COMMAND_STAGED: return 0;
    case OMNI_FLEX_COMMAND_DUPLICATE:
        luaL_error(L, "a click handler can invoke at most one Flex command");
    case OMNI_FLEX_COMMAND_FULL:
        luaL_error(L, "the widget has too many pending Flex commands");
    }
    return 0;
}

int logMessage(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    auto *instance = scriptInstance(L);
    int count = lua_gettop(L);
    bool asynchronous = instance == nullptr || isServiceCall(vm);
    if (count == 0 || (!asynchronous && instance->messages[OMNI_MESSAGE_LOG].size() >= maximumLogs)) {
        return 0;
    }
    luaL_checkstack(L, count * 2, "log");
    for (int i = 1; i <= count; i++) {
        luaL_tolstring(L, i, nullptr);
        if (i < count) { lua_pushliteral(L, " "); }
    }
    lua_concat(L, count * 2 - 1);
    size_t length = 0;
    const char *text = lua_tolstring(L, -1, &length);
    length = std::min(length, maximumLogLength);
    if (asynchronous) {
        queueServiceMessage(L, OMNI_MESSAGE_LOG, text, length);
    } else {
        storeMessage(L, instance, OMNI_MESSAGE_LOG, text, length);
    }
    return 0;
}

std::string normalizedPath(const std::string &path) {
    std::vector<std::string> parts;
    size_t start = 0;
    while (start <= path.size()) {
        size_t end = path.find('/', start);
        if (end == std::string::npos) {
            end = path.size();
        }
        std::string part = path.substr(start, end - start);
        if (part == "..") {
            if (parts.empty()) {
                return {};
            }
            parts.pop_back();
        } else if (!part.empty() && part != ".") {
            parts.push_back(part);
        }
        start = end + 1;
    }
    std::string result;
    for (const std::string &part : parts) {
        result += result.empty() ? part : "/" + part;
    }
    return result;
}

std::string modulePath(const std::string &requester, const std::string &spec) {
    std::string stem = requester.size() > 5 && requester.compare(requester.size() - 5, 5, ".luau") == 0
        ? requester.substr(0, requester.size() - 5)
        : requester;
    size_t entryLength = stem == "init" ? 4 : stem == "component" ? 9
        : stem.size() > 5 && stem.compare(stem.size() - 5, 5, "/init") == 0 ? 5
        : stem.size() > 10 && stem.compare(stem.size() - 10, 10, "/component") == 0 ? 10 : 0;
    std::string self = entryLength != 0 ? stem.substr(0, stem.size() - entryLength) : stem;
    size_t slash = self.rfind('/');
    std::string directory = slash == std::string::npos ? "" : self.substr(0, slash);
    if (spec.rfind("@self/", 0) == 0) {
        return normalizedPath(self + "/" + spec.substr(6));
    }
    if (spec.rfind("./", 0) == 0 || spec.rfind("../", 0) == 0) {
        return normalizedPath(directory + "/" + spec);
    }
    if (spec.rfind("@component/", 0) == 0) {
        std::string name = spec.substr(11);
        size_t widgets = requester.rfind("/widgets/");
        if (widgets == std::string::npos && requester.rfind("widgets/", 0) != 0) {
            return {};
        }
        if (name.empty() || name == "." || name == ".." || name.find('/') != std::string::npos || name.find('\0') != std::string::npos) {
            return {};
        }
        return (widgets == std::string::npos ? "" : requester.substr(0, widgets + 1)) + "widgets/" + name + "/component";
    }
    return {};
}

int loadingModule = 0;

int requirePath(lua_State *L, const std::string &path, const char *spec, const std::string **resolved = nullptr) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    if (path.empty()) {
        luaL_error(L, "require \"%s\": paths must start with ./, ../, @self/ or @component/", spec);
    }
    std::string found;
    for (const char *suffix : {".luau", "/init.luau"}) {
        if (vm->package.modules.count(path + suffix) != 0) {
            found = path + suffix;
            break;
        }
    }
    if (found.empty()) {
        luaL_error(L, "require \"%s\": no module at %s", spec, path.c_str());
    }
    if (resolved != nullptr) { *resolved = &vm->package.modules.find(found)->first; }
    lua_settop(L, 1);
    lua_getref(L, vm->package.modulesRef);
    lua_getfield(L, 2, found.c_str());
    if (lua_touserdata(L, 3) == &loadingModule) {
        luaL_error(L, "require \"%s\": %s requires itself", spec, found.c_str());
    }
    if (!lua_isnil(L, 3)) {
        return 1;
    }
    lua_pop(L, 1);
    lua_pushlightuserdata(L, &loadingModule);
    lua_setfield(L, 2, found.c_str());
    const std::string &source = vm->package.modules[found];
    std::shared_ptr<const std::string> bytecode = compiledBytecode(vm, source.data(), source.size());
    if (!bytecode) {
        luaL_error(L, "require \"%s\": compiler allocation failed", spec);
    }
    lua_State *module = lua_newthread(L);
    lua_State *main = lua_mainthread(L);
    lua_pushvalue(main, LUA_GLOBALSINDEX);
    lua_xmove(main, module, 1);
    lua_replace(module, LUA_GLOBALSINDEX);
    luaL_sandboxthread(module);
    std::string chunk = "@" + found;
    int loaded = luau_load(module, chunk.c_str(), bytecode->data(), bytecode->size(), 0);
    lua_xmove(module, L, 1);
    int status = loaded == 0 ? lua_pcall(L, 0, 1, 0) : LUA_ERRSYNTAX;
    if (status != LUA_OK || lua_isnil(L, -1)) {
        if (status == LUA_OK) {
            lua_pushfstring(L, "module %s returned no value", found.c_str());
        }
        lua_pushnil(L);
        lua_setfield(L, 2, found.c_str());
        lua_error(L);
    }
    lua_pushvalue(L, -1);
    lua_setfield(L, 2, found.c_str());
    return 1;
}

int requireModule(lua_State *L) {
    size_t specLength = 0;
    const char *spec = luaL_checklstring(L, 1, &specLength);
    lua_Debug caller{};
    if (!lua_getinfo(L, 1, "s", &caller) || caller.source == nullptr || caller.source[0] != '@') {
        luaL_error(L, "require is only available to widgets in the shell folder");
    }
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    const std::string requester(caller.source + 1);
    const std::string *resolved = nullptr;
    int results = requirePath(L, modulePath(requester, std::string(spec, specLength)), spec, &resolved);
    auto parent = vm->package.modules.find(requester);
    if (parent != vm->package.modules.end()) {
        auto &edges = vm->package.moduleDependencies[&parent->first];
        if (std::find(edges.begin(), edges.end(), resolved) == edges.end()) { edges.push_back(resolved); }
    }
    if (scriptOwner(L).owner == 0 && vm->package.componentRequireDepth == 0) {
        auto &roots = vm->package.rootModules;
        if (std::find(roots.begin(), roots.end(), resolved) == roots.end()) { roots.push_back(resolved); }
    }
    return results;
}

int requireComponent(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    size_t length = 0;
    const char *name = luaL_checklstring(L, 1, &length);
    struct ComponentRequireScope {
        ShellPackage &package;
        explicit ComponentRequireScope(ShellPackage &value) : package(value) { package.componentRequireDepth++; }
        ~ComponentRequireScope() { package.componentRequireDepth--; }
    } scope(vm->package);
    return requirePath(L, modulePath(vm->package.rootSource, "@component/" + std::string(name, length)), name);
}

int assetReference(lua_State *L) {
    size_t length = 0;
    const char *value = luaL_checklstring(L, 1, &length);
    std::string spec(value, length);
    lua_Debug caller{};
    if (!lua_getinfo(L, 1, "s", &caller) || caller.source == nullptr || caller.source[0] != '@' || spec.rfind("@self/", 0) != 0 || spec.find('\0') != std::string::npos) {
        luaL_error(L, "asset requires an @self/ path from a widget module");
    }
    std::string requester(caller.source + 1);
    size_t widgets = requester.rfind("/widgets/");
    size_t start = widgets == std::string::npos ? 8 : widgets + 9;
    if (widgets == std::string::npos && requester.rfind("widgets/", 0) != 0) {
        luaL_error(L, "asset requires a widget package module");
    }
    size_t end = requester.find('/', start);
    if (end == std::string::npos || end == start) {
        luaL_error(L, "asset requires a widget package module");
    }
    std::string path = modulePath(requester, spec);
    std::string prefix = requester.substr(0, end + 1);
    if (path.size() <= prefix.size() || path.compare(0, prefix.size(), prefix) != 0) {
        luaL_error(L, "asset path escapes its package");
    }
    std::string qualified = "@omni-asset:" + requester.substr(start, end - start) + "/" + path.substr(prefix.size());
    lua_pushlstring(L, qualified.data(), qualified.size());
    return 1;
}

int formatValue(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    auto kind = static_cast<uint8_t>(lua_tointeger(L, lua_upvalueindex(1)));
    double value = luaL_checknumber(L, 1);
    double digits = 0;
    if (kind == OMNI_FORMAT_MEMORY) {
        size_t length = 0;
        const char *style = luaL_optlstring(L, 2, "memory", &length);
        if (length == 4 && std::memcmp(style, "file", 4) == 0) {
            kind = OMNI_FORMAT_FILE;
        } else if (length != 6 || std::memcmp(style, "memory", 6) != 0) {
            luaL_argerror(L, 2, "expected \"memory\" or \"file\"");
        }
    } else {
        digits = std::fmin(std::fmax(std::round(luaL_optnumber(L, 2, 0)), 0.0), 6.0);
    }
    if (vm->formatter == nullptr) {
        luaL_tolstring(L, 1, nullptr);
        return 1;
    }
    char buffer[128];
    size_t length = vm->formatter(vm->formatterContext, kind, value, static_cast<int32_t>(digits), nullptr, 0, nullptr, 0, buffer, sizeof buffer);
    lua_pushlstring(L, buffer, std::min(length, sizeof buffer));
    return 1;
}

int formatDate(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    auto kind = static_cast<uint8_t>(lua_tointeger(L, lua_upvalueindex(1)));
    double seconds = luaL_checknumber(L, 1);
    size_t patternLength = 0;
    const char *pattern = kind == OMNI_FORMAT_DATE ? luaL_checklstring(L, 2, &patternLength) : nullptr;
    size_t zoneLength = 0;
    const char *zone = luaL_optlstring(L, kind == OMNI_FORMAT_DATE ? 3 : 2, nullptr, &zoneLength);
    char buffer[128];
    size_t length = vm->formatter == nullptr ? 0
        : vm->formatter(vm->formatterContext, kind, seconds, 0, pattern, patternLength, zone, zoneLength, buffer, sizeof buffer);
    if (length == 0) {
        lua_pushnil(L);
    } else if (kind == OMNI_FORMAT_OFFSET) {
        lua_pushnumber(L, std::strtod(std::string(buffer, std::min(length, sizeof buffer)).c_str(), nullptr));
    } else {
        lua_pushlstring(L, buffer, std::min(length, sizeof buffer));
    }
    return 1;
}

int measureText(lua_State *L) {
    if (lua_type(L, 1) != LUA_TSTRING) { luaL_argerror(L, 1, "expected a string"); }
    size_t length = 0;
    const char *text = lua_tolstring(L, 1, &length);
    omni_instance *instance = scriptInstance(L);
    if (instance == nullptr || instance->vm->measurer == nullptr) {
        luaL_error(L, "text measurement is unavailable");
    }
    countSteps(L, instance, 1 + (length >> 6));
    omni_wire_node node{};
    FieldCheck check;
    node.lines = 1;
    if (!lua_isnoneornil(L, 2)) {
        luaL_checktype(L, 2, LUA_TTABLE);
        recipeFields(L, 2, {"font", "size", "weight", "letterSpacing", "lineHeight", "maxWidth", "lines", "quarter"},
                     "format.measure", instance);
        const std::pair<const char *, int> fields[] = {
            {"font", AtomFont}, {"size", AtomSize}, {"weight", AtomWeight},
            {"letterSpacing", AtomLetterSpacing}, {"lineHeight", AtomLineHeight},
            {"maxWidth", AtomMaxWidth}, {"lines", AtomLines},
        };
        for (const auto &[name, atom] : fields) {
            lua_rawgetfield(L, 2, name);
            if (!lua_isnil(L, -1)) { readField(L, atom, node, instance, check); }
            lua_pop(L, 1);
        }
        lua_rawgetfield(L, 2, "quarter");
        if (!lua_isnil(L, -1)) {
            luaL_checktype(L, -1, LUA_TBOOLEAN);
            if (lua_toboolean(L, -1)) { node.style |= OMNI_STYLE_QUARTER; }
        }
        lua_pop(L, 1);
    }
    float width = 0;
    float height = 0;
    omni_vm *vm = instance->vm;
    uint32_t style = static_cast<uint32_t>(node.style)
        | (static_cast<uint32_t>(node.text_size) << OMNI_STYLE_SIZE_SHIFT);
    vm->measurer(vm->measurerContext, text, length, style, node.letter_spacing, node.line_height, node.max_width, node.lines,
                 &width, &height);
    lua_pushnumber(L, width);
    lua_pushnumber(L, height);
    return 2;
}

void installFormat(lua_State *L, ShellPackage &package) {
    lua_createtable(L, 0, 6);
    lua_pushcfunction(L, measureText, "measure");
    lua_setfield(L, -2, "measure");
    const std::pair<const char *, unsigned> functions[] = {
        {"number", OMNI_FORMAT_NUMBER}, {"percent", OMNI_FORMAT_PERCENT}, {"bytes", OMNI_FORMAT_MEMORY},
        {"date", OMNI_FORMAT_DATE}, {"offset", OMNI_FORMAT_OFFSET},
    };
    for (const auto &[name, kind] : functions) {
        lua_pushinteger(L, static_cast<int>(kind));
        lua_pushcclosure(L, kind >= OMNI_FORMAT_DATE ? formatDate : formatValue, name, 1);
        lua_setfield(L, -2, name);
    }
    lua_setreadonly(L, -1, true);
    package.formatRef = lua_ref(L, -1);
    lua_pop(L, 1);
}

int timeRead(lua_State *L) {
    if (auto *instance = scriptInstance(L)) {
        instance->deps |= instance->vm->package.secondsBit;
        if (instance->encoding != nullptr) {
            instance->encoding->broadDeps |= instance->vm->package.secondsBit;
        }
    }
    int arguments = lua_gettop(L);
    lua_pushvalue(L, lua_upvalueindex(1));
    lua_insert(L, 1);
    lua_call(L, arguments, LUA_MULTRET);
    return lua_gettop(L);
}

void markTimeReads(lua_State *L) {
    lua_rawgetfield(L, LUA_GLOBALSINDEX, "os");
    for (const char *name : {"time", "date", "clock"}) {
        lua_rawgetfield(L, -1, name);
        lua_pushcclosure(L, timeRead, name, 1);
        lua_rawsetfield(L, -2, name);
    }
    lua_pop(L, 1);
}

}

omni_instance *omni_instance_create(omni_vm *vm) noexcept {
    lua_State *P = vm->thread;
    try {
        auto instance = std::make_unique<omni_instance>();
        instance->vm = vm;
        instance->views[OMNI_VIEW_BAR].nodes.reserve(256);
        instance->views[OMNI_VIEW_BAR].output.reserve(16 * 1024);
        ShellPackage &package = vm->package;
        size_t slot = 0;
        while (slot < package.instances.size() && (package.instances[slot] != nullptr || package.generations[slot] == UINT16_MAX)) {
            slot++;
        }
        if (slot >= 0xFFFF) {
            return nullptr;
        }
        if (slot == package.instances.size()) {
            package.instances.push_back(nullptr);
            package.generations.push_back(0);
        }
        instance->id = (static_cast<uint32_t>(package.generations[slot]) << 16) | static_cast<uint32_t>(slot);
        instance->thread = lua_newthread(P);
        instance->threadRef = lua_ref(P, -1);
        lua_pop(P, 1);
        setScriptDisplay(instance->thread, instance->id);
        buildContext(P, instance.get());
        for (RetainedSurface &surface : instance->retained) { surface.root.owner = scriptOwner(instance->thread); }
        package.instances[slot] = instance.get();
        return instance.release();
    } catch (...) {
        lua_settop(P, 0);
        return nullptr;
    }
}

uint32_t omni_instance_display_id(const omni_instance *instance) noexcept {
    return instance == nullptr ? OMNI_NO_DISPLAY : instance->id;
}

namespace {

struct ReloadStage {
    std::vector<std::string> prefixes;
    std::unordered_map<std::string, std::string> replacements;
    std::vector<std::string> removals;
    std::unordered_set<const std::string *> affected;
};

bool withinReload(const std::string &path, const ReloadStage &stage) {
    for (const std::string &prefix : stage.prefixes) {
        if (path.compare(0, prefix.size(), prefix) == 0) { return true; }
    }
    return false;
}

bool rootRequiresReload(const ShellPackage &package, const ReloadStage &stage) {
    std::vector<const std::string *> pending = package.rootModules;
    std::unordered_set<const std::string *> seen;
    while (!pending.empty()) {
        const std::string *path = pending.back();
        pending.pop_back();
        if (!seen.insert(path).second) { continue; }
        if (withinReload(*path, stage)) { return true; }
        auto edges = package.moduleDependencies.find(path);
        if (edges != package.moduleDependencies.end()) {
            pending.insert(pending.end(), edges->second.begin(), edges->second.end());
        }
    }
    return false;
}

omni_status stageReload(omni_vm *vm, lua_State *L, const uint8_t *names, size_t namesLength,
                        const omni_module_change *changes, size_t changeCount, ReloadStage &stage,
                        char *error, size_t capacity) {
    if (names == nullptr || namesLength == 0 || namesLength > 128 * 1024 || changeCount > 1024
        || (changes == nullptr && changeCount != 0)) {
        copyMessage("invalid component reload envelope", error, capacity);
        return OMNI_ERR_RUNTIME;
    }
    ValueReader reader{names, names + namesLength};
    if (names[0] != OMNI_VALUE_ARRAY || !pushValue(L, reader, 0) || reader.remaining() != 0 || !lua_istable(L, -1) || lua_objlen(L, -1) > 512) {
        copyMessage("component reload requires a bounded widget-name array", error, capacity);
        return OMNI_ERR_RUNTIME;
    }
    int count = lua_objlen(L, -1);
    std::unordered_set<std::string> uniqueNames;
    for (int index = 1; index <= count; index++) {
        lua_rawgeti(L, 1, index);
        size_t length = 0;
        const char *bytes = lua_type(L, -1) == LUA_TSTRING ? lua_tolstring(L, -1, &length) : nullptr;
        if (bytes == nullptr || length == 0 || length > 128) {
            copyMessage("invalid component reload widget name", error, capacity);
            return OMNI_ERR_RUNTIME;
        }
        std::string name(bytes, length);
        lua_pop(L, 1);
        if (name == "." || name == ".." || name.find('/') != std::string::npos || name.find('\0') != std::string::npos
            || !uniqueNames.insert(name).second) {
            copyMessage("invalid or duplicate component reload widget name", error, capacity);
            return OMNI_ERR_RUNTIME;
        }
        std::string path = modulePath(vm->package.rootSource, "@component/" + name);
        if (path.empty()) {
            copyMessage("component reload requires a package root", error, capacity);
            return OMNI_ERR_RUNTIME;
        }
        stage.prefixes.push_back(path.substr(0, path.rfind('/') + 1));
    }
    std::unordered_set<std::string> paths;
    size_t finalCount = vm->package.modules.size();
    stage.replacements.reserve(changeCount);
    for (size_t index = 0; index < changeCount; index++) {
        const omni_module_change &change = changes[index];
        if (change.path == nullptr || change.path_length == 0 || change.path_length > 4096
            || (change.source == nullptr && change.source_length != 0) || (change.remove && change.source_length != 0)) {
            copyMessage("invalid component module replacement", error, capacity);
            return OMNI_ERR_RUNTIME;
        }
        std::string path(change.path, change.path_length);
        if (path.find('\0') != std::string::npos || normalizedPath(path) != path || path == vm->package.rootSource
            || path.size() < 5 || path.compare(path.size() - 5, 5, ".luau") != 0
            || !withinReload(path, stage) || !paths.insert(path).second) {
            copyMessage("component reload cannot change root/shared modules or repeat a path", error, capacity);
            return OMNI_ERR_RUNTIME;
        }
        bool exists = vm->package.modules.find(path) != vm->package.modules.end();
        if (change.remove) {
            if (exists) { finalCount--; }
            stage.removals.push_back(std::move(path));
        } else {
            if (!exists) { finalCount++; }
            stage.replacements.emplace(std::move(path), std::string(change.source == nullptr ? "" : change.source, change.source_length));
        }
    }
    if (finalCount > vm->package.moduleLimit) {
        copyMessage("component reload exceeds the configured module limit", error, capacity);
        return OMNI_ERR_RUNTIME;
    }
    if (rootRequiresReload(vm->package, stage)) {
        copyMessage("the root retains an affected component export and requires a full reload", error, capacity);
        return OMNI_ERR_RELOAD_REQUIRED;
    }
    for (const auto &module : vm->package.modules) {
        if (withinReload(module.first, stage)) { stage.affected.insert(&module.first); }
    }
    vm->package.modules.reserve(finalCount);
    return OMNI_OK;
}

struct ReloadRefs {
    lua_State *L;
    int owners = LUA_NOREF;
    std::vector<int> keys;
    ~ReloadRefs() {
        lua_unref(L, owners);
        for (int key : keys) { lua_unref(L, key); }
    }
};

omni_status retireReloadOwners(omni_vm *vm, lua_State *L, int ownersRef, uint64_t budget,
                               char *error, size_t capacity) {
    omni_status result = OMNI_OK;
    lua_getref(L, ownersRef);
    int count = lua_objlen(L, -1);
    lua_settop(L, 0);
    for (int index = 1; index <= count; index++) {
        lua_getref(L, ownersRef);
        lua_rawgeti(L, 1, index);
        lua_rawgeti(L, 2, 1);
        int instanceRef = lua_ref(L, 3);
        struct InstanceRef {
            lua_State *L;
            int ref;
            ~InstanceRef() { lua_unref(L, ref); }
        } instance{L, instanceRef};
        lua_rawgeti(L, 2, 2);
        omni_status status = OMNI_OK;
        char detail[512]{};
        if (lua_isfunction(L, 4)) {
            lua_pushvalue(L, 4);
            lua_pushvalue(L, 3);
            {
                ComponentOwnerScope owner(L, vm->package, 3);
                CallScope scope(vm, budget);
                status = finish(vm, L, lua_pcall(L, 1, 0, 0), detail, sizeof detail);
            }
            status = enforceBudget(vm, status, detail, sizeof detail);
        } else if (!lua_isnil(L, 4)) {
            copyMessage("component deinit must be a function", detail, sizeof detail);
            status = OMNI_ERR_RUNTIME;
        }
        lua_settop(L, 0);
        lua_getref(L, instanceRef);
        componentServiceOwner(L, 1, false);
        lua_settop(L, 0);
        if (status == OMNI_ERR_MEMORY || status == OMNI_ERR_INTERNAL) {
            copyMessage(detail, error, capacity);
            return status;
        }
        if (status != OMNI_OK && result == OMNI_OK) {
            copyMessage(detail, error, capacity);
            result = OMNI_ERR_COMPONENT;
        }
    }
    return result;
}

void commitReload(omni_vm *vm, lua_State *L, ReloadStage &stage, const ReloadRefs &refs) {
    ShellPackage &package = vm->package;
    lua_getref(L, package.modulesRef);
    for (int key : refs.keys) {
        lua_getref(L, key);
        lua_pushnil(L);
        lua_rawset(L, -3);
    }
    lua_pop(L, 1);
    for (auto edges = package.moduleDependencies.begin(); edges != package.moduleDependencies.end();) {
        if (stage.affected.count(edges->first) != 0) {
            edges = package.moduleDependencies.erase(edges);
        } else {
            auto &list = edges->second;
            list.erase(std::remove_if(list.begin(), list.end(), [&](const std::string *path) {
                return stage.affected.count(path) != 0;
            }), list.end());
            ++edges;
        }
    }
    for (const std::string &path : stage.removals) { package.modules.erase(path); }
    for (auto entry = stage.replacements.begin(); entry != stage.replacements.end();) {
        auto current = package.modules.find(entry->first);
        if (current != package.modules.end()) {
            current->second.swap(entry->second);
            ++entry;
        } else {
            auto next = entry++;
            package.modules.insert(stage.replacements.extract(next));
        }
    }
}

}

omni_status omni_vm_reload_components(omni_vm *vm, const uint8_t *widget_names, size_t names_length,
    const omni_module_change *changes, size_t change_count, uint64_t budget_ns, char *error, size_t error_capacity) noexcept {
    if (vm == nullptr) { return OMNI_ERR_INTERNAL; }
    if (vm->inCall) { return OMNI_ERR_REENTRANT; }
    lua_State *L = vm->thread;
    try {
        lua_settop(L, 0);
        ReloadStage stage;
        omni_status status = stageReload(vm, L, widget_names, names_length, changes, change_count, stage, error, error_capacity);
        if (status != OMNI_OK) { lua_settop(L, 0); return status; }
        ReloadRefs refs{L, LUA_NOREF, {}};
        refs.keys.reserve(stage.affected.size());
        for (const std::string *path : stage.affected) {
            lua_pushlstring(L, path->data(), path->size());
            refs.keys.push_back(lua_ref(L, -1));
            lua_pop(L, 1);
        }
        lua_getref(L, vm->package.componentRetireRef);
        lua_insert(L, 1);
        {
            CallScope scope(vm, budget_ns);
            status = finish(vm, L, lua_pcall(L, 1, 1, 0), error, error_capacity);
        }
        status = enforceBudget(vm, status, error, error_capacity);
        if (status != OMNI_OK) { lua_settop(L, 0); return status; }
        refs.owners = lua_ref(L, -1);
        lua_settop(L, 0);
        status = retireReloadOwners(vm, L, refs.owners, budget_ns, error, error_capacity);
        if (status != OMNI_OK && status != OMNI_ERR_COMPONENT) { lua_settop(L, 0); return status; }
        commitReload(vm, L, stage, refs);
        lua_settop(L, 0);
        return status;
    } catch (...) {
        lua_settop(L, 0);
        copyMessage("component reload could not allocate its staged replacement", error, error_capacity);
        return OMNI_ERR_MEMORY;
    }
}

omni_status omni_vm_configure_components(omni_vm *vm, const uint8_t *value, size_t length, uint64_t budget_ns, char *error, size_t error_capacity) noexcept {
    if (vm->inCall) {
        return OMNI_ERR_REENTRANT;
    }
    if (value == nullptr || length == 0 || length > 4 * 1024 * 1024) {
        copyMessage("component configuration must contain at most 4 MiB of encoded values", error, error_capacity);
        return OMNI_ERR_RUNTIME;
    }
    struct SeedScope {
        omni_vm *vm;
        ~SeedScope() { clearStoreSeeds(vm); }
    } seeds{vm};
    lua_State *L = vm->thread;
    try {
        lua_settop(L, 0);
        lua_getref(L, vm->package.componentConfigRef);
        ValueReader reader{value, value + length};
        if (!pushValue(L, reader, 0) || reader.remaining() != 0) {
            lua_settop(L, 0);
            copyMessage("component configuration could not be decoded", error, error_capacity);
            return OMNI_ERR_RUNTIME;
        }
        omni_status status;
        {
            CallScope scope(vm, budget_ns);
            status = finish(vm, L, lua_pcall(L, 1, 0, 0), error, error_capacity);
        }
        lua_settop(L, 0);
        return enforceBudget(vm, status, error, error_capacity);
    } catch (...) {
        lua_settop(L, 0);
        copyMessage("unexpected exception configuring components", error, error_capacity);
        return OMNI_ERR_INTERNAL;
    }
}

void omni_instance_destroy(omni_instance *instance) noexcept {
    if (instance == nullptr) {
        return;
    }
    try {
        retireWindowRequests(instance->vm, instance->id);
        instance->vm->problems.recheck();
        instance->vm->problems.drop([&](const ProblemOrigin &origin) { return origin.view != 0 && origin.instance == instance->id; });
        ShellPackage &package = instance->vm->package;
        size_t slot = instance->id & 0xFFFF;
        if (slot < package.instances.size() && package.instances[slot] == instance) {
            package.instances[slot] = nullptr;
            package.generations[slot]++;
        }
        lua_State *M = instance->vm->main;
        for (int ref : {instance->threadRef, instance->ctxRef, instance->dataRef, instance->stateRef}) {
            lua_unref(M, ref);
        }
        for (RetainedSurface &surface : instance->retained) { clearRetained(M, surface); }
        for (auto &entry : instance->activities) { clearUnit(M, *entry.second); }
        for (ViewOutput &view : instance->views) {
            clearSelections(M, view);
            lua_unref(M, view.actionsRef);
        }
    } catch (...) {
    }
    delete instance;
}

void invalidateActivityData(omni_instance *instance, lua_State *L, const char *key) {
    lua_getref(L, instance->vm->package.dataKeysRef);
    lua_rawgetfield(L, -1, key);
    if (lua_isnumber(L, -1)) {
        uint64_t bit = 1ull << lua_tointeger(L, -1);
        instance->pendingActivityData |= bit == instance->vm->package.barBit ? bit | OMNI_DEPS_BAR_STYLE : bit;
    }
    lua_pop(L, 2);
}

omni_status omni_instance_set_window_offer(omni_instance *instance, const char *view_name, size_t view_name_length, double width, double height) noexcept {
    if (instance == nullptr || view_name == nullptr || view_name_length == 0 || view_name_length > 128
        || !std::isfinite(width) || !std::isfinite(height) || width <= 0 || height <= 0) {
        return OMNI_ERR_INTERNAL;
    }
    std::string_view name(view_name, view_name_length);
    if (name.front() == '.' || name.find_first_of("/\\:") != std::string_view::npos
        || std::any_of(name.begin(), name.end(), [](unsigned char character) { return character < 0x20 || character == 0x7F; })) {
        return OMNI_ERR_INTERNAL;
    }
    if (instance->vm->inCall) { return OMNI_ERR_REENTRANT; }
    lua_State *P = instance->vm->thread;
    try {
        lua_getref(P, instance->ctxRef);
        lua_createtable(P, 0, 3);
        lua_pushlstring(P, view_name, view_name_length);
        lua_setfield(P, -2, "name");
        lua_pushnumber(P, width);
        lua_setfield(P, -2, "w");
        lua_pushnumber(P, height);
        lua_setfield(P, -2, "h");
        lua_setreadonly(P, -1, true);
        lua_setfield(P, -2, "view");
        lua_settop(P, 0);
        instance->retained[OMNI_VIEW_WINDOW].root.dirty = true;
        return OMNI_OK;
    } catch (...) {
        lua_settop(P, 0);
        return OMNI_ERR_MEMORY;
    }
}

omni_status omni_instance_set_number(omni_instance *instance, const char *key, double value) noexcept {
    if (instance->vm->inCall) {
        return OMNI_ERR_REENTRANT;
    }
    lua_State *P = instance->vm->thread;
    try {
        lua_getref(P, instance->dataRef);
        lua_pushnumber(P, value);
        lua_setfield(P, -2, key);
        invalidateActivityData(instance, P, key);
        lua_settop(P, 0);
        return OMNI_OK;
    } catch (...) {
        lua_settop(P, 0);
        return OMNI_ERR_MEMORY;
    }
}

omni_status omni_instance_set_string(omni_instance *instance, const char *key, const char *value, size_t length) noexcept {
    if (instance->vm->inCall) {
        return OMNI_ERR_REENTRANT;
    }
    lua_State *P = instance->vm->thread;
    try {
        lua_getref(P, instance->dataRef);
        lua_pushlstring(P, value, length);
        lua_setfield(P, -2, key);
        invalidateActivityData(instance, P, key);
        lua_settop(P, 0);
        return OMNI_OK;
    } catch (...) {
        lua_settop(P, 0);
        return OMNI_ERR_MEMORY;
    }
}

omni_status omni_instance_set_value(omni_instance *instance, const char *key, const uint8_t *value, size_t length) noexcept {
    if (instance->vm->inCall) {
        return OMNI_ERR_REENTRANT;
    }
    lua_State *P = instance->vm->thread;
    try {
        lua_getref(P, instance->dataRef);
        ValueReader reader{value, value + length};
        int depthLimit = std::strcmp(key, "notifications") == 0 ? maximumDepth : maximumValueDepth;
        if (!pushValue(P, reader, 0, false, depthLimit) || reader.remaining() != 0) {
            lua_settop(P, 0);
            return OMNI_ERR_INTERNAL;
        }
        lua_setfield(P, -2, key);
        invalidateActivityData(instance, P, key);
        lua_settop(P, 0);
        return OMNI_OK;
    } catch (...) {
        lua_settop(P, 0);
        return OMNI_ERR_MEMORY;
    }
}

void listProblems(omni_vm *vm) {
    std::vector<std::string> &listed = vm->problems.listed;
    listed.clear();
    auto add = [&](const std::string &message) {
        if (listed.size() < OMNI_PROBLEM_LIMIT
            && std::find(listed.begin(), listed.end(), message) == listed.end()) { listed.push_back(message); }
    };
    auto addAll = [&](const RenderUnit &unit) { std::for_each(unit.problems.begin(), unit.problems.end(), add); };
    for (const omni_instance *instance : vm->package.instances) {
        if (instance == nullptr) { continue; }
        for (const auto &entry : instance->activities) { addAll(*entry.second); }
        for (size_t view = 0; view < viewCount; view++) {
            const RetainedSurface &surface = instance->retained[view];
            if (!surface.active && instance->views[view].output.empty()) { continue; }
            if (surface.visible || !surface.root.dirty) { addAll(surface.root); }
            for (const auto &entry : surface.units) { addAll(*entry.second); }
        }
    }
    for (const auto *problems : {&vm->problems.kept, &vm->problems.found}) {
        for (const ScriptProblem &problem : *problems) { add(problem.message); }
    }
}

uint64_t omni_vm_problem_revision(const omni_vm *vm) noexcept {
    return vm->problems.revision;
}

void omni_vm_recheck_problems(omni_vm *vm) noexcept {
    vm->problems.recheck();
    visitUnits(vm, [](RenderUnit &unit) { unit.failing = false; });
}

size_t omni_vm_problem_count(omni_vm *vm) noexcept {
    listProblems(vm);
    return vm->problems.listed.size();
}

const char *omni_vm_problem(const omni_vm *vm, size_t index, size_t *length) noexcept {
    if (index >= vm->problems.listed.size()) {
        *length = 0;
        return nullptr;
    }
    const std::string &message = vm->problems.listed[index];
    *length = message.size();
    return message.data();
}

const char *omni_element_type(size_t element) noexcept {
    return element < std::size(elementTypes) ? elementTypes[element].name : nullptr;
}

const char *omni_element_property(size_t element, size_t index) noexcept {
    if (element >= std::size(elementTypes)) { return nullptr; }
    for (int atom = 0; atom < AtomCount; atom++) {
        if (elementTypes[element].fields.contains(atom) && index-- == 0) { return atomNames[atom].text; }
    }
    return nullptr;
}

uint32_t omni_vm_string_count(const omni_vm *vm) noexcept {
    return vm->package.strings.count;
}

size_t omni_vm_string_bytes(const omni_vm *vm) noexcept {
    return vm->package.strings.arena.size();
}

void omni_vm_reset_strings(omni_vm *vm) noexcept {
    if (vm->inCall) {
        return;
    }
    ShellPackage &package = vm->package;
    package.strings = InternTable{};
    package.pendingStrings.clear();
    package.pendingCount = 0;
    package.epoch++;
    for (omni_instance *instance : package.instances) {
        if (instance == nullptr) {
            continue;
        }
        for (RetainedSurface &surface : instance->retained) { clearRetained(vm->main, surface); }
        for (auto &entry : instance->activities) { clearUnit(vm->main, *entry.second); }
        instance->activities.clear();
        instance->activityRevision = 0;
        for (ViewOutput &view : instance->views) {
            view.output.clear();
            clearSelections(vm->main, view);
        }
    }
}

bool omni_instance_needs_render(omni_instance *instance, omni_view view, uint64_t changed) noexcept {
    if (instance == nullptr || instance->vm->inCall || static_cast<unsigned>(view) >= viewCount) { return true; }
    RetainedSurface &surface = instance->retained[view];
    if (surface.root.dirty || surface.root.failure != OMNI_OK || surface.assemble || instance->activityRevision != instance->vm->package.componentRevision
        || needsRender(instance, surface.root.cache, changed)) { return true; }
    for (const auto &entry : surface.units) {
        const RenderUnit &unit = *entry.second;
        if (unit.live && (unit.dirty || needsRender(instance, unit.cache, changed))) { return true; }
    }
    for (const auto &entry : instance->activities) {
        if (entry.second->dirty || needsRender(instance, entry.second->cache, instance->pendingActivityData)) { return true; }
    }
    return false;
}

omni_status omni_instance_render(omni_instance *instance, omni_view view, uint64_t budget_ns, omni_render_stats *stats, char *error, size_t error_capacity) noexcept {
    if (stats == nullptr) { return OMNI_ERR_INTERNAL; }
    *stats = omni_render_stats{};
    omni_status status = omni_instance_begin_update(instance, view, UINT64_MAX, true);
    if (status != OMNI_OK) { return status; }
    do {
        omni_render_step_stats step{};
        status = omni_instance_step_update(instance, view, budget_ns, &step, error, error_capacity);
        stats->cpu_ns += step.render.cpu_ns;
        stats->encode_cpu_ns += step.render.encode_cpu_ns;
        stats->new_strings += step.render.new_strings;
        stats->changed |= step.render.changed;
        if (step.done) { stats->deps = step.render.deps; return status; }
    } while (status == OMNI_OK);
    return status;
}

omni_status omni_instance_reserve_drag(omni_instance *instance, omni_view view, uint32_t declaration, uint32_t action,
                                      uint64_t source, omni_owner_token *owner, uint64_t *id, omni_resource_id *resources,
                                      size_t capacity, size_t *count, char *error, size_t errorCapacity) noexcept {
    if (instance == nullptr) { return OMNI_ERR_INTERNAL; }
    return reserveDrag(instance->vm, instance->id, view, declaration, action, source, owner, id, resources,
                       capacity, count, error, errorCapacity);
}

omni_status omni_instance_reserve_drop(omni_instance *instance, omni_view view, uint32_t action, uint64_t source,
                                     omni_owner_token *owner, uint64_t *id, char *error, size_t capacity) noexcept {
    if (instance == nullptr) { return OMNI_ERR_INTERNAL; }
    return reserveDrop(instance->vm, instance->id, view, action, source, owner, id, error, capacity);
}

bool omni_instance_action_owner(omni_instance *instance, omni_view view, uint32_t action, omni_owner_token *owner) noexcept {
    if (owner != nullptr) { *owner = {}; }
    if (instance == nullptr || owner == nullptr || instance->vm->inCall) { return false; }
    lua_State *L = instance->vm->thread;
    int top = lua_gettop(L);
    try {
        bool valid = pushPublishedAction(instance->vm, instance->id, view, action, L, *owner);
        lua_settop(L, top);
        return valid;
    } catch (...) {
        lua_settop(L, top);
        *owner = {};
        return false;
    }
}

omni_status omni_instance_resolve_anchor(omni_instance *instance, omni_view view, omni_owner_token owner,
    omni_desktop_anchor anchor, omni_anchor_step *steps, size_t capacity, size_t *count, char *error, size_t error_capacity) noexcept {
    if (count != nullptr) { *count = 0; }
    if (instance == nullptr || count == nullptr || (capacity != 0 && steps == nullptr)) { return OMNI_ERR_INTERNAL; }
    if (instance->vm->inCall) { return OMNI_ERR_REENTRANT; }
    try {
        std::vector<omni_anchor_step> path;
        uint64_t unit = 0;
        std::string message;
        if (anchor.epoch != instance->vm->package.epoch
            || !locateAnchor(instance, view, owner, anchor.key, true, anchor.unit, path, unit, message)) {
            copyMessage(message.empty() ? "anchor_unavailable" : message.c_str(), error, error_capacity);
            return OMNI_ERR_STALE_ACTION;
        }
        if (path.size() > capacity) { copyMessage("anchor path capacity exceeded", error, error_capacity); return OMNI_ERR_RUNTIME; }
        std::copy(path.begin(), path.end(), steps);
        *count = path.size();
        return OMNI_OK;
    } catch (...) {
        copyMessage("could not resolve desktop anchor", error, error_capacity);
        return OMNI_ERR_INTERNAL;
    }
}

static omni_status invokeInstance(omni_instance *instance, omni_view view, uint32_t action, uint64_t source,
    const uint8_t *event, size_t event_length, uint64_t budget_ns, char *error, size_t error_capacity,
    const omni_flex_command_sink *sink, bool clicked) noexcept {
    omni_vm *vm = instance->vm;
    if (vm->inCall) {
        return OMNI_ERR_REENTRANT;
    }
    if (static_cast<unsigned>(view) >= viewCount) {
        return OMNI_ERR_INTERNAL;
    }
    lua_State *L = instance->thread;
    ScriptSourceScope origin(L, {instance->id, view, source});
    try {
        lua_settop(L, 0);
        omni_owner_token captured{};
        if (!pushPublishedAction(vm, instance->id, view, action, L, captured)) {
            copyMessage("the click handler is no longer available", error, error_capacity);
            return OMNI_ERR_STALE_ACTION;
        }
        bool component = captured.owner != 0;
        int arguments = 1;
        if (event_length > 0) {
            ValueReader reader{event, event + event_length};
            if (!pushValue(L, reader, 0) || reader.remaining() != 0) {
                lua_settop(L, 0);
                copyMessage("the click event could not be decoded", error, error_capacity);
                return OMNI_ERR_INTERNAL;
            }
            arguments = 2;
        }
        omni_status status;
        {
            ComponentOwnerScope owner(L, vm->package, component ? 2 : 0);
            CallScope scope(vm, budget_ns);
            instance->handling = true;
            omni_owner_token token = scriptOwner(L);
            captureCount(vm, &omni_capture_stats::input_handlers);
            instance->flexCommandSink = sink;
            const bool grantClick = clicked && source != 0;
            if (grantClick) { vm->clickGrant = token; }
            int result = lua_pcall(L, arguments, 0, 0);
            if (grantClick) { vm->clickGrant.generation = 0; }
            instance->flexCommandSink = nullptr;
            status = finish(vm, L, result, error, error_capacity);
            instance->handling = false;
            invalidateOwner(vm, token);
            if (component && status == OMNI_ERR_RUNTIME && !vm->latched) {
                lua_getref(L, vm->package.componentOwnerRef);
                lua_pushstring(L, error != nullptr && error_capacity > 0 ? error : "component handler failed");
                reportComponentFailure(L, vm->package, lua_gettop(L) - 1, lua_gettop(L));
                status = OMNI_ERR_COMPONENT;
            }
        }
        lua_settop(L, 0);
        return enforceBudget(vm, status, error, error_capacity);
    } catch (...) {
        vm->clickGrant.generation = 0;
        instance->flexCommandSink = nullptr;
        instance->handling = false;
        lua_settop(L, 0);
        copyMessage("unexpected exception", error, error_capacity);
        return OMNI_ERR_INTERNAL;
    }
}

omni_status omni_instance_invoke(omni_instance *instance, omni_view view, uint32_t action, uint64_t source,
    const uint8_t *event, size_t event_length, uint64_t budget_ns, char *error, size_t error_capacity, bool clicked) noexcept {
    return invokeInstance(instance, view, action, source, event, event_length, budget_ns, error, error_capacity, nullptr, clicked);
}

omni_status omni_instance_invoke_click(omni_instance *instance, omni_view view, uint32_t action, uint64_t source,
    const uint8_t *event, size_t event_length, uint64_t budget_ns, char *error, size_t error_capacity,
    const omni_flex_command_sink *sink, bool clicked) noexcept {
    if (source == 0 || (view != OMNI_VIEW_BAR && view != OMNI_VIEW_POPOUT && view != OMNI_VIEW_WINDOW)
        || !sink || !sink->stage) {
        return OMNI_ERR_INTERNAL;
    }
    return invokeInstance(instance, view, action, source, event, event_length, budget_ns, error, error_capacity, sink, clicked);
}

omni_status omni_instance_trigger(omni_instance *instance, const uint8_t *event, size_t event_length, uint64_t budget_ns, char *error, size_t error_capacity) noexcept {
    omni_vm *vm = instance->vm;
    if (vm->inCall) {
        return OMNI_ERR_REENTRANT;
    }
    lua_State *L = instance->thread;
    ScriptSourceScope origin(L, {instance->id, OMNI_VIEW_NONE, 0});
    try {
        lua_settop(L, 0);
        lua_rawgetfield(L, LUA_GLOBALSINDEX, "trigger");
        if (!lua_isfunction(L, 1)) {
            lua_settop(L, 0);
            copyMessage("the widget has no trigger function", error, error_capacity);
            return OMNI_ERR_RUNTIME;
        }
        lua_getref(L, instance->ctxRef);
        ValueReader reader{event, event + event_length};
        if (!pushValue(L, reader, 0) || reader.remaining() != 0) {
            lua_settop(L, 0);
            copyMessage("the trigger event could not be decoded", error, error_capacity);
            return OMNI_ERR_INTERNAL;
        }
        omni_status status;
        {
            CallScope scope(vm, budget_ns);
            instance->handling = true;
            captureCount(vm, &omni_capture_stats::trigger_handlers);
            status = finish(vm, L, lua_pcall(L, 2, 0, 0), error, error_capacity);
            instance->handling = false;
            invalidateOwner(vm, scriptOwner(L));
        }
        lua_settop(L, 0);
        return enforceBudget(vm, status, error, error_capacity);
    } catch (...) {
        lua_settop(L, 0);
        copyMessage("unexpected exception", error, error_capacity);
        return OMNI_ERR_INTERNAL;
    }
}

const uint8_t *omni_instance_output(const omni_instance *instance, omni_view view, size_t *size) noexcept {
    if (static_cast<unsigned>(view) >= viewCount) {
        *size = 0;
        return nullptr;
    }
    *size = instance->views[view].output.size();
    return instance->views[view].output.data();
}

size_t omni_instance_message_count(const omni_instance *instance, omni_message_kind kind) noexcept {
    return static_cast<unsigned>(kind) < 2 ? instance->messages[kind].size() : 0;
}

const char *omni_instance_message(const omni_instance *instance, omni_message_kind kind, size_t index, size_t *length) noexcept {
    if (static_cast<unsigned>(kind) >= 2 || index >= instance->messages[kind].size()) {
        *length = 0;
        return nullptr;
    }
    const std::string &message = instance->messages[kind][index];
    *length = message.size();
    return message.data();
}

void omni_instance_clear_messages(omni_instance *instance) noexcept {
    for (auto &list : instance->messages) {
        list.clear();
    }
}

void omni_instance_discard_output(omni_instance *instance, omni_view view) noexcept {
    if (static_cast<unsigned>(view) < viewCount) {
        instance->views[view].output.clear();
        instance->vm->problems.revision++;
        clearSelections(instance->vm->main, instance->views[view]);
        instance->retained[view].assemble = true;
    }
}

omni_status omni_instance_begin_update(omni_instance *instance, omni_view view, uint64_t changed, bool visible) noexcept {
    if (instance == nullptr || static_cast<unsigned>(view) >= viewCount) { return OMNI_ERR_INTERNAL; }
    if (instance->vm->inCall) { return OMNI_ERR_REENTRANT; }
    try {
        RetainedSurface &surface = instance->retained[view];
        surface.active = true;
        if (surface.visible != visible) { instance->vm->problems.revision++; }
        surface.visible = visible;
        surface.pass++;
        instance->activityPass++;
        surface.root.dirty = surface.root.dirty || changed == UINT64_MAX || needsRender(instance, surface.root.cache, changed);
        uint64_t activityData = std::exchange(instance->pendingActivityData, 0);
        for (auto &entry : instance->activities) {
            entry.second->dirty = entry.second->dirty || needsRender(instance, entry.second->cache, activityData);
        }
        for (auto &entry : surface.units) {
            RenderUnit &unit = *entry.second;
            unit.dirty = unit.dirty || needsRender(instance, unit.cache, changed);
        }
        return OMNI_OK;
    } catch (...) {
        return OMNI_ERR_INTERNAL;
    }
}

omni_status omni_instance_step_update(omni_instance *instance, omni_view view, uint64_t budget_ns,
                                     omni_render_step_stats *stats, char *error, size_t error_capacity) noexcept {
    if (instance == nullptr || stats == nullptr || static_cast<unsigned>(view) >= viewCount) { return OMNI_ERR_INTERNAL; }
    if (instance->vm->inCall) { return OMNI_ERR_REENTRANT; }
    *stats = omni_render_step_stats{};
    RetainedSurface &surface = instance->retained[view];
    if (!surface.active) { finishUpdate(instance, surface, stats); return OMNI_OK; }
    try {
        if (instance->activityRevision != instance->vm->package.componentRevision) {
            omni_status status = discoverActivities(instance, budget_ns, stats, error, error_capacity);
            if (status != OMNI_OK) { finishUpdate(instance, surface, stats); }
            return status;
        }
        for (auto &entry : instance->activities) {
            if (!entry.second->dirty || entry.second->attempted == instance->activityPass) { continue; }
            omni_status status = evaluateActivity(instance, *entry.second, budget_ns, stats, error, error_capacity);
            if (status != OMNI_OK) { finishUpdate(instance, surface, stats); }
            return status;
        }
        if (!surface.visible) { finishUpdate(instance, surface, stats); return OMNI_OK; }
        if (surface.root.dirty && surface.root.attempted != surface.pass) {
            omni_status status = evaluateUnit(instance, surface, surface.root, view, budget_ns, stats, error, error_capacity);
            if (status != OMNI_OK) { finishUpdate(instance, surface, stats); }
            return status;
        }
        if (RenderUnit *unit = dirtyMountedUnit(surface, surface.root.cache, 0)) {
            omni_status status = evaluateUnit(instance, surface, *unit, view, budget_ns, stats, error, error_capacity);
            if (status != OMNI_OK) { finishUpdate(instance, surface, stats); }
            return status;
        }
        omni_status status = surface.assemble ? assembleSurface(instance, surface, view, stats, error, error_capacity) : OMNI_OK;
        finishUpdate(instance, surface, stats);
        return status;
    } catch (...) {
        clearMountInputs(instance->thread, surface);
        instance->encoding = nullptr;
        instance->retaining = nullptr;
        lua_settop(instance->thread, 0);
        finishUpdate(instance, surface, stats);
        copyMessage("unexpected exception updating retained units", error, error_capacity);
        return OMNI_ERR_INTERNAL;
    }
}

void omni_instance_cancel_update(omni_instance *instance, omni_view view) noexcept {
    if (instance != nullptr && !instance->vm->inCall && static_cast<unsigned>(view) < viewCount) {
        instance->retained[view].active = false;
    }
}

uint64_t omni_instance_background_dependencies(const omni_instance *instance) noexcept {
    return instance == nullptr ? 0 : backgroundDependencies(instance);
}
