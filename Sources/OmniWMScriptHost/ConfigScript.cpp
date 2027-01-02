// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

#include "ScriptModules.h"
#include "ScriptUTF8.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <initializer_list>
#include <limits>
#include <string_view>
#include <utility>

namespace {

using namespace omni_detail;

constexpr int actionTag = 1;
constexpr uint32_t timerCallbackBase = uint32_t{1} << 31;
static_assert(OMNI_CONFIG_DECLARATION_LIMIT < timerCallbackBase);
constexpr size_t maximumRuleFields = 14;
constexpr size_t maximumDestinationFields = 8;
std::atomic<uint64_t> liveVMs{0};
std::atomic<uint64_t> vmEntries{0};

struct Callback {
    int ref;
    omni_config_location declaration;
    bool event;
    bool timer;
    uint32_t reads;
};

template<typename Payload, uint32_t Capacity>
struct ReleasableCallbackSlots {
    static_assert(Capacity > 0 && Capacity <= 32 && (Capacity & (Capacity - 1)) == 0);

    struct Slot {
        uint32_t identity;
        int ref;
        omni_config_location declaration;
        Payload payload;
    };

    static constexpr uint32_t index(uint32_t identity) { return identity & (Capacity - 1); }

    uint32_t occupiedMask() const { return occupied; }

    uint32_t vacant() const {
        uint32_t available = ~occupied & (UINT32_MAX >> (32 - Capacity));
        return available ? static_cast<uint32_t>(__builtin_ctz(available)) : Capacity;
    }

    Slot *at(uint32_t position) {
        return contains(position) ? &slots[position] : nullptr;
    }

    const Slot *at(uint32_t position) const {
        return contains(position) ? &slots[position] : nullptr;
    }

    const Slot *find(uint32_t identity) const {
        const auto *slot = at(index(identity));
        return slot && slot->identity == identity ? slot : nullptr;
    }

    void reserve(lua_State *L, int function, uint32_t identity, omni_config_location declaration, Payload payload) {
        uint32_t position = index(identity);
        slots[position] = {identity, lua_ref(L, function), declaration, payload};
        occupied |= uint32_t{1} << position;
    }

    void release(lua_State *L, uint32_t position) {
        lua_unref(L, slots[position].ref);
        occupied &= ~(uint32_t{1} << position);
    }

private:
    bool contains(uint32_t position) const {
        return position < Capacity && (occupied & (uint32_t{1} << position));
    }

    std::array<Slot, Capacity> slots{};
    uint32_t occupied = 0;
};

using TimerCallbacks = ReleasableCallbackSlots<omni_config_timer, OMNI_CONFIG_TIMER_LIMIT>;

class LaunchCallbacks {
    static constexpr uint32_t slotLimit =
        OMNI_CONFIG_LAUNCH_JOB_LIMIT + (OMNI_CONFIG_TIMER_LIMIT + 1) * OMNI_CONFIG_COMMAND_LIMIT;

    struct Slot {
        uint32_t identity;
        Callback function;
    };

    std::vector<Slot> slots;
    uint32_t nextIdentity = slotLimit;
    uint32_t firstPending = 0;
    uint32_t count = 0;

    void release(lua_State *L, Slot &slot) {
        lua_unref(L, slot.function.ref);
        slot.identity = 0;
        --count;
    }

public:
    bool empty() const { return count == 0; }
    bool pending() const { return firstPending != 0; }

    const Callback *find(uint32_t identity) const {
        const uint32_t position = identity % slotLimit;
        return identity && position < slots.size() && slots[position].identity == identity ?
            &slots[position].function : nullptr;
    }

    uint32_t reserve(lua_State *L, omni_config_location site, uint32_t reads) {
        if (count == slotLimit || nextIdentity > UINT32_MAX - slotLimit) {
            return 0;
        }
        uint32_t position = 0;
        while (position < slots.size() && slots[position].identity) {
            ++position;
        }
        if (position == slots.size()) {
            if (position == slots.capacity()) {
                const size_t initialSlots = OMNI_CONFIG_LAUNCH_JOB_LIMIT;
                slots.reserve(std::min<size_t>(slotLimit, std::max(initialSlots, slots.capacity() * 2)));
            }
            slots.push_back({});
        }
        const auto identity = nextIdentity + position;
        slots[position] = {identity, {lua_ref(L, 2), site, false, false, reads}};
        if (!firstPending) {
            firstPending = nextIdentity;
        }
        nextIdentity += slotLimit;
        ++count;
        return identity;
    }

    void release(lua_State *L, uint32_t identity) {
        const uint32_t position = identity % slotLimit;
        if (identity && position < slots.size() && slots[position].identity == identity) {
            release(L, slots[position]);
        }
    }

    void finish(lua_State *L, bool commit) {
        if (!commit && firstPending) {
            for (auto &slot : slots) {
                if (slot.identity >= firstPending) {
                    release(L, slot);
                }
            }
        }
        firstPending = 0;
    }

    void clear(lua_State *L) {
        if (!empty()) {
            for (auto &slot : slots) {
                if (slot.identity) {
                    release(L, slot);
                }
            }
        }
        firstPending = 0;
    }
};

struct ConfigVM : ModuleRuntime {
    omni_config_callbacks callbacks;
    std::vector<Callback> functions;
    TimerCallbacks timerCallbacks;
    LaunchCallbacks launchCallbacks;
    uint32_t nextTimerIdentity = timerCallbackBase;
    uint32_t pendingTimers = 0;
    uint32_t cancelledTimers = 0;
    uint32_t rearmedTimers = 0;
    std::array<double, OMNI_CONFIG_TIMER_LIMIT> timerRearmSeconds{};
    unsigned commands = 0;
    unsigned storeWrites = 0;
    bool storeUsed = false;
    std::vector<char> storeBytes;
    bool dwindleStaged = false;
    unsigned logs = 0;
    unsigned actions = 0;
    unsigned bindings = 0;
    unsigned rules = 0;
    unsigned placements = 0;
    unsigned focusPolicies = 0;

    ConfigVM(const omni_config_callbacks &callbacks, void *context)
        : ModuleRuntime(callbacks.read_module, context, trackConfigMetrics ? &vmEntries : nullptr), callbacks(callbacks) {}

    bool declaredFunctionsAreFull() const {
        return functions.size() + __builtin_popcount(timerCallbacks.occupiedMask()) >= OMNI_CONFIG_DECLARATION_LIMIT;
    }

    void releaseTimer(uint32_t position) {
        timerCallbacks.release(thread, position);
        uint32_t bit = uint32_t{1} << position;
        pendingTimers &= ~bit;
        cancelledTimers &= ~bit;
        rearmedTimers &= ~bit;
    }

    void finishTimers(uint32_t mask, bool commit) {
        mask &= pendingTimers;
        for (uint32_t reclaim = commit ? mask & cancelledTimers : mask; reclaim; reclaim &= reclaim - 1) {
            releaseTimer(__builtin_ctz(reclaim));
        }
        pendingTimers &= ~mask;
    }

    void finishLoadedTimers() {
        finishTimers(pendingTimers, true);
        for (uint32_t remaining = rearmedTimers; remaining; remaining &= remaining - 1) {
            uint32_t position = __builtin_ctz(remaining);
            timerCallbacks.at(position)->payload.first_seconds = timerRearmSeconds[position];
        }
        rearmedTimers = 0;
    }

    ~ConfigVM() {
        if (main != nullptr) {
            closeRuntime(*this);
            liveVMs.fetch_sub(1, std::memory_order_relaxed);
        }
    }
};

ConfigVM &declarations(lua_State *L) {
    auto &vm = *static_cast<ConfigVM *>(static_cast<ModuleRuntime *>(lua_callbacks(L)->userdata));
    if (vm.rejected) {
        luaL_error(L, "%s", vm.failure);
    }
    return vm;
}

struct CommandGroup {
    const char *member;
    size_t firstWordLength;
    bool numbers;
};

#include "ConfigCommandGroups.h"

static_assert(commandGroups.size() <= UINT16_MAX + size_t{1});

uint64_t integerSelector(lua_State *L, ConfigVM &vm, int index, omni_config_location site) {
    const double number = lua_tonumber(L, index);
    if (!(number >= 1 && number <= OMNI_CONFIG_MAX_SAFE_INTEGER) || std::trunc(number) != number) {
        reject(L, vm, site, "expected a positive safe integer selector");
    }
    chargeTokenBytes(L, vm, sizeof(number), site);
    return static_cast<uint64_t>(number);
}

omni_config_word numberWord(lua_State *L, ConfigVM &vm, int index, omni_config_location site, bool numbers) {
    if (!numbers) {
        return omni_config_word{{}, integerSelector(L, vm, index, site)};
    }
    const double number = lua_tonumber(L, index);
    if (!std::isfinite(number)) {
        reject(L, vm, site, "expected a finite number");
    }
    chargeTokenBytes(L, vm, sizeof(number), site);
    return omni_config_word{{}, 0, number, true};
}

int command(lua_State *L) {
    ConfigVM &vm = declarations(L);
    auto site = declarationSite(L, vm);
    std::array<omni_config_word, LUA_MINSTACK> words;
    const int count = lua_gettop(L);
    if (static_cast<size_t>(count) >= words.size()) {
        reject(L, vm, site, "invalid number of command words");
    }
    if (vm.actions == OMNI_CONFIG_DECLARATION_LIMIT) {
        reject(L, vm, site, "config action limit exceeded");
    }
    const auto group = static_cast<uint16_t>(lua_tointeger(L, lua_upvalueindex(1)));
    chargeTokenBytes(L, vm, commandGroups[group].firstWordLength, site);
    for (int i = 0; i < count; i++) {
        const int index = i + 1;
        words[i] = lua_type(L, index) == LUA_TNUMBER
            ? numberWord(L, vm, index, site, commandGroups[group].numbers)
            : omni_config_word{token(L, vm, index, site), 0};
    }
    auto *action = static_cast<uint32_t *>(lua_newuserdatatagged(L, sizeof(uint32_t), actionTag));
    if (!vm.callbacks.resolve(vm.context, group, words.data(), count, site, action, vm.failure, sizeof vm.failure)) {
        reject(L, vm, site, vm.failure[0] ? vm.failure : "invalid command");
    }
    vm.actions++;
    return 1;
}

int unknownCommandMember(lua_State *L) {
    ConfigVM &vm = declarations(L);
    const auto site = declarationSite(L, vm);
    const auto key = token(L, vm, 2, site);
    for (size_t offset = 0; offset < key.length;) {
        const size_t width = utf8Width(key.data + offset, key.length - offset);
        if (width == 0) {
            reject(L, vm, site, "expected a valid UTF-8 command member");
        }
        offset += width;
    }
    std::snprintf(vm.failure, sizeof vm.failure, "Unknown command member '%.*s'.", static_cast<int>(key.length), key.data);
    reject(L, vm, site, vm.failure);
}

void installCommands(lua_State *L) {
    lua_createtable(L, 0, static_cast<int>(commandGroups.size()));
    for (size_t group = 0; group < commandGroups.size(); ++group) {
        const char *member = commandGroups[group].member;
        lua_pushinteger(L, static_cast<int>(group));
        lua_pushcclosure(L, command, member, 1);
        lua_setfield(L, -2, member);
    }
    lua_createtable(L, 0, 2);
    lua_pushcfunction(L, unknownCommandMember, "cmd");
    lua_setfield(L, -2, "__index");
    lua_pushboolean(L, false);
    lua_setfield(L, -2, "__metatable");
    lua_setreadonly(L, -1, true);
    lua_setmetatable(L, -2);
    lua_setreadonly(L, -1, true);
    lua_setfield(L, -2, "cmd");
}

constexpr std::string_view dwindleRead = "dwindle";
constexpr std::string_view marksRead = "marks";
constexpr std::string_view appsRead = "apps";
constexpr std::string_view rulesRead = "rules";
constexpr std::string_view workspaceBarRead = "workspaceBar";
constexpr std::string_view shellRead = "shell";
constexpr std::string_view inactiveDimmingRead = "inactiveDimming";
constexpr std::array readNames{
    "workspaceWindows", "windows", "workspaces", "monitors", "placement", "focusTarget", dwindleRead.data(),
    marksRead.data(), appsRead.data(), rulesRead.data(), workspaceBarRead.data(), shellRead.data(),
    inactiveDimmingRead.data(), "topmost"
};
constexpr std::array readBits{
    OMNI_CONFIG_READ_WORKSPACE_WINDOWS, OMNI_CONFIG_READ_WINDOWS, OMNI_CONFIG_READ_WORKSPACES, OMNI_CONFIG_READ_MONITORS,
    OMNI_CONFIG_READ_PLACEMENT, OMNI_CONFIG_READ_FOCUS_TARGET, OMNI_CONFIG_READ_DWINDLE, OMNI_CONFIG_READ_MARKS,
    OMNI_CONFIG_READ_APPS, OMNI_CONFIG_READ_RULES, OMNI_CONFIG_READ_WORKSPACE_BAR, OMNI_CONFIG_READ_SHELL,
    OMNI_CONFIG_READ_INACTIVE_DIMMING, OMNI_CONFIG_READ_TOPMOST
};
static_assert(readNames.size() == readBits.size());
constexpr std::string_view framesRead = "frames";
constexpr std::string_view columnsRead = "columns";
constexpr std::string_view detailsRead = "details";
constexpr uint32_t snapshotSections = OMNI_CONFIG_READ_LISTS | OMNI_CONFIG_READ_DWINDLE |
    OMNI_CONFIG_READ_MARKS | OMNI_CONFIG_READ_APPS | OMNI_CONFIG_READ_RULES | OMNI_CONFIG_READ_WORKSPACE_BAR |
    OMNI_CONFIG_READ_SHELL | OMNI_CONFIG_READ_INACTIVE_DIMMING;
constexpr std::array dwindleDirections{"left", "right", "up", "down"};
static_assert(OMNI_CONFIG_DWINDLE_DOWN == dwindleDirections.size());
constexpr uint16_t framedLists = OMNI_CONFIG_READ_WORKSPACE_WINDOWS | OMNI_CONFIG_READ_WINDOWS | OMNI_CONFIG_READ_MONITORS;
constexpr uint16_t columnedLists = OMNI_CONFIG_READ_WORKSPACE_WINDOWS | OMNI_CONFIG_READ_WINDOWS;
constexpr uint32_t detailedLists = OMNI_CONFIG_READ_WORKSPACE_WINDOWS | OMNI_CONFIG_READ_WINDOWS |
    OMNI_CONFIG_READ_WORKSPACES | OMNI_CONFIG_READ_MONITORS;
constexpr uint32_t detailsMask = detailedLists << OMNI_CONFIG_READ_DETAIL_SHIFT;
static_assert(detailsMask == (OMNI_CONFIG_READ_WORKSPACE_WINDOW_DETAILS | OMNI_CONFIG_READ_WINDOW_DETAILS |
    OMNI_CONFIG_READ_WORKSPACE_DETAILS | OMNI_CONFIG_READ_MONITOR_DETAILS));
static_assert((framedLists << OMNI_CONFIG_READ_FRAME_SHIFT) ==
    (OMNI_CONFIG_READ_WORKSPACE_WINDOW_FRAMES | OMNI_CONFIG_READ_WINDOW_FRAMES | OMNI_CONFIG_READ_MONITOR_FRAMES));
static_assert((columnedLists << OMNI_CONFIG_READ_COLUMN_SHIFT) ==
    (OMNI_CONFIG_READ_WORKSPACE_WINDOW_COLUMNS | OMNI_CONFIG_READ_WINDOW_COLUMNS));
static_assert(((OMNI_CONFIG_READ_LISTS << OMNI_CONFIG_READ_FRAME_SHIFT) &
    (OMNI_CONFIG_READ_WORKSPACE_WINDOW_COLUMNS | OMNI_CONFIG_READ_WINDOW_COLUMNS)) == 0);
static_assert(OMNI_CONFIG_READ_LISTS == (OMNI_CONFIG_READ_WORKSPACE_WINDOWS | OMNI_CONFIG_READ_WINDOWS |
    OMNI_CONFIG_READ_WORKSPACES | OMNI_CONFIG_READ_MONITORS | OMNI_CONFIG_READ_PLACEMENT | OMNI_CONFIG_READ_FOCUS_TARGET));

uint32_t readMask(lua_State *L, ConfigVM &vm, omni_config_location site) {
    if (!lua_istable(L, -1)) {
        reject(L, vm, site, "reads expects an array of lookup names");
    }
    const int table = lua_gettop(L);
    const int length = lua_objlen(L, table);
    if (length > static_cast<int>(readNames.size()) + 3) {
        reject(L, vm, site, "too many lookup names in reads");
    }
    uint32_t mask = 0;
    bool frames = false;
    bool columns = false;
    bool details = false;
    int count = 0;
    lua_pushnil(L);
    while (lua_next(L, table)) {
        const double index = lua_type(L, -2) == LUA_TNUMBER ? lua_tonumber(L, -2) : 0;
        if (!(index >= 1 && index <= length && index == static_cast<int>(index))) {
            reject(L, vm, site, "reads expects consecutive array indices");
        }
        auto word = token(L, vm, -1, site);
        const std::string_view name(word.data, word.length);
        const bool framesName = name == framesRead;
        const bool columnsName = name == columnsRead;
        const bool detailsName = name == detailsRead;
        auto it = std::find(readNames.begin(), readNames.end(), name);
        const bool modifier = framesName || columnsName || detailsName;
        if (it == readNames.end() && !modifier) {
            reject(L, vm, site,
                "unknown read; expected workspaceWindows, windows, workspaces, monitors, placement, focusTarget, dwindle, "
                "marks, apps, rules, frames, columns, details or topmost");
        }
        const uint32_t bit = modifier ? 0 : readBits[it - readNames.begin()];
        if (framesName ? frames : columnsName ? columns : detailsName ? details : (mask & bit) != 0) {
            reject(L, vm, site, "duplicate lookup name in reads");
        }
        frames |= framesName;
        columns |= columnsName;
        details |= detailsName;
        mask |= bit;
        ++count;
        lua_pop(L, 1);
    }
    if (count != length) {
        reject(L, vm, site, "reads expects consecutive array indices");
    }
    const uint32_t lists = mask;
    if ((mask & OMNI_CONFIG_READ_TOPMOST) && !(mask & (OMNI_CONFIG_READ_WINDOWS | OMNI_CONFIG_READ_WORKSPACE_WINDOWS))) {
        reject(L, vm, site, "topmost needs windows or workspaceWindows in the same reads");
    }
    if (frames) {
        const uint16_t framed = lists & framedLists;
        if (!framed) {
            reject(L, vm, site, "frames needs workspaceWindows, windows or monitors in the same reads");
        }
        mask |= framed << OMNI_CONFIG_READ_FRAME_SHIFT;
    }
    if (columns) {
        const uint16_t columned = lists & columnedLists;
        if (!columned) {
            reject(L, vm, site, "columns needs workspaceWindows or windows in the same reads");
        }
        mask |= columned << OMNI_CONFIG_READ_COLUMN_SHIFT;
    }
    if (details) {
        const auto detailed = lists & detailedLists;
        if (!detailed) {
            reject(L, vm, site, "details needs workspaceWindows, windows, workspaces or monitors in the same reads");
        }
        mask |= detailed << OMNI_CONFIG_READ_DETAIL_SHIFT;
    }
    return mask;
}

struct EventFilterStorage {
    std::vector<omni_config_span> bundleId, workspace, monitor;

    static omni_config_filter_values view(const std::vector<omni_config_span> &values) {
        return {values.data(), values.size()};
    }
};

omni_config_span filterWord(lua_State *L, ConfigVM &vm, omni_config_location site) {
    if (lua_type(L, -1) != LUA_TSTRING) {
        reject(L, vm, site, "event filter values must be strings");
    }
    return token(L, vm, -1, site);
}

void readFilterValues(lua_State *L, ConfigVM &vm, omni_config_location site, std::vector<omni_config_span> &values) {
    if (lua_type(L, -1) == LUA_TSTRING) {
        chargeTokenBytes(L, vm, sizeof(omni_config_span), site);
        values.push_back(filterWord(L, vm, site));
        return;
    }
    if (!lua_istable(L, -1)) {
        reject(L, vm, site, "an event filter field needs a string or a nonempty list of strings");
    }
    const int table = lua_gettop(L);
    const size_t length = lua_objlen(L, table);
    if (length == 0) {
        reject(L, vm, site, "an event filter list must not be empty");
    }
    if (length > (OMNI_CONFIG_BYTE_LIMIT - vm.tokenBytes) / sizeof(omni_config_span)) {
        reject(L, vm, site, "config declarations exceeded their byte limit");
    }
    chargeTokenBytes(L, vm, length * sizeof(omni_config_span), site);
    values.resize(length);
    size_t used = 0;
    lua_pushnil(L);
    while (lua_next(L, table)) {
        const double index = lua_tonumber(L, -2);
        if (lua_type(L, -2) != LUA_TNUMBER || !(index >= 1 && index <= static_cast<double>(length)) || std::trunc(index) != index) {
            reject(L, vm, site, "an event filter list must be a dense array of strings");
        }
        values[static_cast<size_t>(index) - 1] = filterWord(L, vm, site);
        ++used;
        lua_pop(L, 1);
    }
    if (used != length) {
        reject(L, vm, site, "an event filter list must be a dense array of strings");
    }
}

void readEventFilter(lua_State *L, ConfigVM &vm, omni_config_location site, EventFilterStorage &filter) {
    if (!lua_istable(L, -1)) {
        reject(L, vm, site, "an event filter must be a table");
    }
    const int table = lua_gettop(L);
    lua_pushnil(L);
    while (lua_next(L, table)) {
        const auto word = token(L, vm, -2, site);
        const std::string_view key(word.data, word.length);
        if (key == "bundleId") {
            readFilterValues(L, vm, site, filter.bundleId);
        } else if (key == "workspace") {
            readFilterValues(L, vm, site, filter.workspace);
        } else if (key == "monitor") {
            readFilterValues(L, vm, site, filter.monitor);
        } else {
            reject(L, vm, site, "unknown event filter field; expected bundleId, workspace or monitor");
        }
        lua_pop(L, 1);
    }
}

omni_config_binding_options callbackOptions(lua_State *L, ConfigVM &vm, omni_config_location site,
    bool binding, bool function, bool *fromWidgets = nullptr, EventFilterStorage *filter = nullptr) {
    omni_config_binding_options options{};
    if (lua_isnoneornil(L, 3)) {
        return options;
    }
    if (!lua_istable(L, 3)) {
        reject(L, vm, site, "callback options must be a table");
    }
    lua_pushnil(L);
    while (lua_next(L, 3)) {
        auto span = token(L, vm, -2, site);
        std::string_view key(span.data, span.length);
        if (binding && key == "modeKey") {
            options.mode_key = token(L, vm, -1, site);
        } else if (binding && key == "mode") {
            options.mode = token(L, vm, -1, site);
        } else if (binding && key == "label") {
            options.label = token(L, vm, -1, site);
        } else if (binding && key == "repeatWhileHeld") {
            if (lua_type(L, -1) != LUA_TBOOLEAN) {
                reject(L, vm, site, "repeatWhileHeld expects a boolean");
            }
            options.repeat_while_held = lua_toboolean(L, -1) != 0;
        } else if (binding && key == "onRelease") {
            if (lua_type(L, -1) != LUA_TBOOLEAN) {
                reject(L, vm, site, "onRelease expects a boolean");
            }
            options.on_release = lua_toboolean(L, -1) != 0;
        } else if (function && key == "reads") {
            options.reads = readMask(L, vm, site);
        } else if (fromWidgets && key == "fromWidgets") {
            if (lua_type(L, -1) != LUA_TBOOLEAN) {
                reject(L, vm, site, "fromWidgets expects a boolean");
            }
            *fromWidgets = lua_toboolean(L, -1) != 0;
        } else if (filter && key == "filter") {
            readEventFilter(L, vm, site, *filter);
        } else {
            reject(L, vm, site, binding ?
                "unknown keymap.set option; expected modeKey, mode, label, repeatWhileHeld, onRelease or reads on a function" :
                fromWidgets ? "unknown command option; expected reads or fromWidgets" :
                filter ? "unknown event option; expected reads or filter" : "unknown callback option; expected reads");
        }
        lua_pop(L, 1);
    }
    if (options.mode_key.data && options.mode.data) {
        reject(L, vm, site, "keymap.set takes modeKey or mode, not both");
    }
    if (options.repeat_while_held && options.on_release) {
        reject(L, vm, site, "repeatWhileHeld and onRelease cannot both be true");
    }
    return options;
}

uint32_t registerFunction(lua_State *L, ConfigVM &vm, omni_config_location site, uint32_t reads, bool event = false) {
    if (vm.declaredFunctionsAreFull()) {
        reject(L, vm, site, "config function limit exceeded");
    }
    uint32_t id = static_cast<uint32_t>(vm.functions.size());
    vm.functions.push_back({lua_ref(L, 2), site, event, false, reads});
    return id;
}

double timerInterval(lua_State *L, ConfigVM &vm, int index, omni_config_location site) {
    double seconds = lua_tonumber(L, index);
    if (!std::isfinite(seconds) || seconds < OMNI_CONFIG_TIMER_MINIMUM_SECONDS ||
        seconds > static_cast<double>(INT64_MAX / 1000000000)) {
        std::snprintf(vm.failure, sizeof vm.failure, "timer interval must be at least %u second and fit in signed nanoseconds",
            OMNI_CONFIG_TIMER_MINIMUM_SECONDS);
        reject(L, vm, site, vm.failure);
    }
    return seconds;
}

int cancelTimer(lua_State *L) {
    auto &vm = declarations(L);
    if (lua_gettop(L) != 0) {
        reject(L, vm, declarationSite(L, vm), "timer.cancel expects no arguments");
    }
    uint32_t identity = lua_tounsigned(L, lua_upvalueindex(1));
    if (vm.timerCallbacks.find(identity)) {
        uint32_t bit = uint32_t{1} << TimerCallbacks::index(identity);
        vm.cancelledTimers |= bit;
        vm.rearmedTimers &= ~bit;
    }
    return 0;
}

int rearmTimer(lua_State *L) {
    auto &vm = declarations(L);
    auto site = declarationSite(L, vm);
    if (lua_gettop(L) != 1 || lua_type(L, 1) != LUA_TNUMBER) {
        reject(L, vm, site, "timer.rearm expects one numeric interval");
    }
    double seconds = timerInterval(L, vm, 1, site);
    uint32_t identity = lua_tounsigned(L, lua_upvalueindex(1));
    uint32_t position = TimerCallbacks::index(identity);
    uint32_t bit = uint32_t{1} << position;
    bool live = vm.timerCallbacks.find(identity) && !(vm.cancelledTimers & bit);
    if (live) {
        if (vm.invoking) {
            if (vm.commands == OMNI_CONFIG_COMMAND_LIMIT) {
                reject(L, vm, site, "callback command limit exceeded");
            }
            ++vm.commands;
        }
        vm.timerRearmSeconds[position] = seconds;
        vm.rearmedTimers |= bit;
    }
    lua_pushboolean(L, live);
    return 1;
}

int addTimer(lua_State *L) {
    auto &vm = declarations(L);
    auto site = declarationSite(L, vm);
    if (lua_gettop(L) < 2 || lua_gettop(L) > 3 || !lua_istable(L, 1) || !lua_isfunction(L, 2)) {
        reject(L, vm, site, "omniwm.timer expects an interval table and a function");
    }
    if (vm.invoking && vm.commands == OMNI_CONFIG_COMMAND_LIMIT) {
        reject(L, vm, site, "callback command limit exceeded");
    }
    uint32_t position = vm.timerCallbacks.vacant();
    if (position == OMNI_CONFIG_TIMER_LIMIT) {
        reject(L, vm, site, "timer limit exceeded");
    }
    if (!vm.nextTimerIdentity) {
        reject(L, vm, site, "timer handle identity limit exceeded");
    }
    lua_pushnil(L);
    if (!lua_next(L, 1)) {
        reject(L, vm, site, "a timer needs afterSeconds or everySeconds");
    }
    auto key = token(L, vm, -2, site);
    std::string_view name(key.data, key.length);
    bool repeats = name == "everySeconds";
    if ((!repeats && name != "afterSeconds") || lua_type(L, -1) != LUA_TNUMBER) {
        reject(L, vm, site, "a timer needs numeric afterSeconds or everySeconds");
    }
    double seconds = timerInterval(L, vm, -1, site);
    lua_pop(L, 1);
    if (lua_next(L, 1)) {
        reject(L, vm, site, "a timer accepts only one interval");
    }
    const auto options = callbackOptions(L, vm, site, false, true);
    if (!lua_isnoneornil(L, 3) && !options.reads) {
        reject(L, vm, site, "timer callback options must declare at least one read");
    }
    if (!vm.invoking && vm.declaredFunctionsAreFull()) {
        reject(L, vm, site, "config function limit exceeded");
    }
    uint32_t identity = vm.nextTimerIdentity | position;
    vm.timerCallbacks.reserve(L, 2, identity, site, {identity, repeats, seconds, options.reads, 0});
    vm.nextTimerIdentity += OMNI_CONFIG_TIMER_LIMIT;
    vm.pendingTimers |= uint32_t{1} << position;
    if (vm.invoking) {
        ++vm.commands;
    }
    lua_createtable(L, 0, 2);
    lua_pushunsigned(L, identity);
    lua_pushcclosure(L, cancelTimer, "cancel", 1);
    lua_setfield(L, -2, "cancel");
    lua_pushunsigned(L, identity);
    lua_pushcclosure(L, rearmTimer, "rearm", 1);
    lua_setfield(L, -2, "rearm");
    lua_setreadonly(L, -1, true);
    return 1;
}

template<bool event>
int namedFunction(lua_State *L) {
    ConfigVM &vm = declarations(L);
    auto site = declarationSite(L, vm);
    if (vm.invoking) {
        reject(L, vm, site, event ? "omniwm.on is only available while loading the config" :
            "omniwm.command is only available while loading the config");
    }
    if (!vm.callbacks.named_function || lua_gettop(L) < 2 || lua_gettop(L) > 3 || !lua_isfunction(L, 2)) {
        reject(L, vm, site, event ? "omniwm.on expects an event name and a function" :
            "omniwm.command expects a name and a function");
    }
    auto name = token(L, vm, 1, site);
    bool fromWidgets = false;
    EventFilterStorage filter;
    const auto options = callbackOptions(L, vm, site, false, true, event ? nullptr : &fromWidgets,
        event ? &filter : nullptr);
    if (fromWidgets && !validFlexCommandName(name.data, name.length)) {
        reject(L, vm, site, "a command exported to widgets needs a nonempty, single-line UTF-8 name");
    }
    uint32_t id = registerFunction(L, vm, site, options.reads, event);
    const omni_config_event_filter fields{
        EventFilterStorage::view(filter.bundleId), EventFilterStorage::view(filter.workspace),
        EventFilterStorage::view(filter.monitor)
    };
    const bool filtered = fields.bundle_id.count || fields.workspace.count || fields.monitor.count;
    if (!vm.callbacks.named_function(vm.context, event, name, id, {options.reads, fromWidgets, filtered ? &fields : nullptr},
        site, vm.failure, sizeof vm.failure)) {
        reject(L, vm, site, vm.failure[0] ? vm.failure : "invalid named function");
    }
    return 0;
}

int bindKey(lua_State *L) {
    ConfigVM &vm = declarations(L);
    auto site = declarationSite(L, vm);
    const int count = lua_gettop(L);
    if (vm.invoking) {
        reject(L, vm, site, "keymap.set is only available while loading the config");
    }
    if (count < 2 || count > 3 || (!lua_isnoneornil(L, 3) && !lua_istable(L, 3))) {
        reject(L, vm, site, "keymap.set expects a chord, a command or function, and an optional table");
    }
    if (vm.bindings == OMNI_CONFIG_DECLARATION_LIMIT) {
        reject(L, vm, site, "config binding limit exceeded");
    }
    omni_config_span chord = token(L, vm, 1, site);
    const auto *action = static_cast<const uint32_t *>(lua_touserdatatagged(L, 2, actionTag));
    const bool function = lua_isfunction(L, 2) && vm.callbacks.bind_function;
    if (action == nullptr && !function) {
        reject(L, vm, site, "expected a function or an action from omniwm.cmd or omniwm.act");
    }
    const auto options = callbackOptions(L, vm, site, true, function);
    bool bound = function
        ? vm.callbacks.bind_function(vm.context, chord, registerFunction(L, vm, site, options.reads),
            options, site, vm.failure, sizeof vm.failure)
        : vm.callbacks.bind(vm.context, chord, *action, options, site, vm.failure, sizeof vm.failure);
    if (!bound) {
        reject(L, vm, site, vm.failure[0] ? vm.failure : "invalid binding");
    }
    vm.bindings++;
    return 0;
}

int declareMode(lua_State *L) {
    ConfigVM &vm = declarations(L);
    auto site = declarationSite(L, vm);
    if (vm.invoking) {
        reject(L, vm, site, "keymap.mode is only available while loading the config");
    }
    const int count = lua_gettop(L);
    if (!vm.callbacks.mode || count < 1 || count > 2 || lua_type(L, 1) != LUA_TSTRING ||
        (!lua_isnoneornil(L, 2) && !lua_istable(L, 2))) {
        reject(L, vm, site, "keymap.mode expects a mode name and an optional table");
    }
    if (vm.actions == OMNI_CONFIG_DECLARATION_LIMIT) {
        reject(L, vm, site, "config action limit exceeded");
    }
    const auto name = token(L, vm, 1, site);
    bool oneShot = false;
    if (!lua_isnoneornil(L, 2)) {
        lua_pushnil(L);
        while (lua_next(L, 2)) {
            const auto key = token(L, vm, -2, site);
            if (std::string_view(key.data, key.length) != "oneShot") {
                reject(L, vm, site, "unknown keymap.mode option; expected oneShot");
            }
            if (lua_type(L, -1) != LUA_TBOOLEAN) {
                reject(L, vm, site, "oneShot expects a boolean");
            }
            oneShot = lua_toboolean(L, -1) != 0;
            lua_pop(L, 1);
        }
    }
    auto *action = static_cast<uint32_t *>(lua_newuserdatatagged(L, sizeof(uint32_t), actionTag));
    if (!vm.callbacks.mode(vm.context, name, oneShot, site, action, vm.failure, sizeof vm.failure)) {
        reject(L, vm, site, vm.failure[0] ? vm.failure : "invalid mode");
    }
    vm.actions++;
    return 1;
}

struct FieldMessages {
    const char *tooMany;
    const char *badValue;
};

struct RulePassThrough {
    std::array<omni_config_span, OMNI_CONFIG_RULE_PASS_THROUGH_LIMIT> chords;
    size_t length = 0;
    bool present = false;

    void read(lua_State *L, ConfigVM &vm, omni_config_location site) {
        constexpr const char *badShape = "rule passThrough expects a dense list of keyboard chord strings";
        if (!lua_istable(L, -1)) {
            reject(L, vm, site, badShape);
        }
        const int table = lua_gettop(L);
        length = lua_objlen(L, table);
        if (length > chords.size()) {
            reject(L, vm, site, "too many keyboard chords in rule passThrough");
        }
        chargeTokenBytes(L, vm, length * sizeof(omni_config_span), site);
        size_t used = 0;
        lua_pushnil(L);
        while (lua_next(L, table)) {
            const double index = lua_type(L, -2) == LUA_TNUMBER ? lua_tonumber(L, -2) : 0;
            if (!(index >= 1 && index <= static_cast<double>(length)) ||
                std::trunc(index) != index || lua_type(L, -1) != LUA_TSTRING) {
                reject(L, vm, site, badShape);
            }
            const auto value = token(L, vm, -1, site);
            if (value.length > OMNI_CONFIG_RULE_CHORD_BYTE_LIMIT) {
                reject(L, vm, site, "a keyboard chord in rule passThrough is too long");
            }
            chords[static_cast<size_t>(index) - 1] = value;
            ++used;
            lua_pop(L, 1);
        }
        if (used != length) {
            reject(L, vm, site, badShape);
        }
        present = true;
    }
};

template <bool readsPassThrough = false>
size_t readFields(lua_State *L, ConfigVM &vm, int index, omni_config_location site, omni_config_field *fields,
    size_t capacity, FieldMessages messages, RulePassThrough *passThrough = nullptr) {
    size_t count = 0;
    lua_pushnil(L);
    while (lua_next(L, index)) {
        if (!readsPassThrough && count == capacity) {
            reject(L, vm, site, messages.tooMany);
        }
        omni_config_field field{};
        field.name = token(L, vm, -2, site);
        if constexpr (readsPassThrough) {
            if (std::string_view(field.name.data, field.name.length) == "passThrough") {
                passThrough->read(L, vm, site);
                lua_pop(L, 1);
                continue;
            }
            if (count == capacity) {
                reject(L, vm, site, messages.tooMany);
            }
        }
        switch (lua_type(L, -1)) {
        case LUA_TSTRING:
            field.kind = OMNI_CONFIG_STRING;
            field.string_value = token(L, vm, -1, site);
            break;
        case LUA_TNUMBER:
            field.kind = OMNI_CONFIG_NUMBER;
            field.number_value = lua_tonumber(L, -1);
            break;
        case LUA_TBOOLEAN:
            field.kind = OMNI_CONFIG_BOOLEAN;
            field.bool_value = lua_toboolean(L, -1) != 0;
            break;
        default:
            reject(L, vm, site, messages.badValue);
        }
        fields[count++] = field;
        lua_pop(L, 1);
    }
    return count;
}

int addRule(lua_State *L) {
    ConfigVM &vm = declarations(L);
    auto site = declarationSite(L, vm);
    if (vm.invoking) {
        reject(L, vm, site, "omniwm.rule is only available while loading the config");
    }
    if (!vm.callbacks.rule || lua_gettop(L) != 1 || !lua_istable(L, 1)) {
        reject(L, vm, site, "omniwm.rule expects one table of rule fields");
    }
    if (vm.rules == OMNI_CONFIG_DECLARATION_LIMIT) {
        reject(L, vm, site, "config rule limit exceeded");
    }
    std::array<omni_config_field, maximumRuleFields> fields;
    RulePassThrough passThrough;
    const size_t count = readFields<true>(L, vm, 1, site, fields.data(), fields.size(),
        {"too many fields in rule", "rule fields must be strings, numbers or booleans"}, &passThrough);
    if (!vm.callbacks.rule(vm.context, fields.data(), count,
        passThrough.present ? passThrough.chords.data() : nullptr, passThrough.length,
        site, vm.failure, sizeof vm.failure)) {
        reject(L, vm, site, vm.failure[0] ? vm.failure : "invalid rule");
    }
    vm.rules++;
    return 0;
}

struct PolicyParser {
    lua_State *L;
    ConfigVM &vm;
    omni_config_location site;

    template<typename Visit>
    void fields(int index, const char *requirement, Visit visit) {
        if (!lua_istable(L, index)) {
            reject(L, vm, site, requirement);
        }
        const int table = lua_absindex(L, index);
        lua_pushnil(L);
        while (lua_next(L, table)) {
            const auto key = token(L, vm, -2, site);
            visit(std::string_view(key.data, key.length));
            lua_pop(L, 1);
        }
    }

    omni_config_span name(const char *label = "placement names") {
        const auto value = token(L, vm, -1, site);
        if (!value.length || value.length > OMNI_CONFIG_PLACEMENT_NAME_BYTE_LIMIT) {
            std::snprintf(vm.failure, sizeof vm.failure, "%s need 1 to %u UTF-8 bytes", label,
                OMNI_CONFIG_PLACEMENT_NAME_BYTE_LIMIT);
            reject(L, vm, site, vm.failure);
        }
        for (size_t offset = 0; offset < value.length;) {
            const size_t width = utf8Width(value.data + offset, value.length - offset);
            if (!width) {
                std::snprintf(vm.failure, sizeof vm.failure, "%s must be valid UTF-8", label);
                reject(L, vm, site, vm.failure);
            }
            offset += width;
        }
        return value;
    }
};

struct PlacementParser : PolicyParser {
    void readMatch(omni_config_placement_policy &policy) {
        fields(-1, "placement match expects a table", [&](std::string_view key) {
            if (key == "bundleId") {
                policy.match_bundle_id = name();
            } else if (key == "workspace") {
                policy.match_workspace = name();
            } else if (key == "display") {
                policy.match_display = name();
            } else {
                reject(L, vm, site, "unknown placement match field");
            }
        });
    }

    bool tabbed() {
        if (lua_type(L, -1) != LUA_TBOOLEAN) {
            reject(L, vm, site, "placement tabbed expects a boolean");
        }
        return lua_toboolean(L, -1) != 0;
    }

    omni_config_niri_placement_kind actionKind() {
        const auto value = token(L, vm, -1, site);
        const std::string_view kind(value.data, value.length);
        if (kind == "default") {
            return OMNI_CONFIG_NIRI_PLACEMENT_DEFAULT;
        }
        if (kind == "own-column") {
            return OMNI_CONFIG_NIRI_PLACEMENT_OWN_COLUMN;
        }
        if (kind == "focused-tab") {
            return OMNI_CONFIG_NIRI_PLACEMENT_FOCUSED_TAB;
        }
        reject(L, vm, site, "unknown placement action kind; expected default, own-column or focused-tab");
    }

    omni_config_niri_placement action() {
        omni_config_niri_placement result{};
        bool hasKind = false;
        bool hasTabbed = false;
        fields(-1, "placement action expects a table", [&](std::string_view key) {
            if (key == "kind") {
                result.kind = actionKind();
                hasKind = true;
            } else if (key == "tabbed") {
                result.tabbed = tabbed();
                hasTabbed = true;
            } else {
                reject(L, vm, site, "unknown placement action field");
            }
        });
        if (!hasKind) {
            reject(L, vm, site, "placement action requires kind");
        }
        if (hasTabbed && result.kind != OMNI_CONFIG_NIRI_PLACEMENT_OWN_COLUMN) {
            reject(L, vm, site, "placement tabbed is only available for own-column");
        }
        return result;
    }

    int32_t count() {
        const double value = lua_type(L, -1) == LUA_TNUMBER ? lua_tonumber(L, -1) : 0;
        if (!(value >= 1 && value <= OMNI_CONFIG_PLACEMENT_COLUMN_COUNT_LIMIT) || std::trunc(value) != value) {
            reject(L, vm, site, "placement count must be a positive signed 32-bit integer");
        }
        return static_cast<int32_t>(value);
    }

    void readAtColumnCount(omni_config_placement_policy &policy) {
        bool hasAction = false;
        fields(-1, "placement atColumnCount expects a table", [&](std::string_view key) {
            if (key == "count") {
                policy.at_column_count = count();
            } else if (key == "action") {
                policy.at_count_action = action();
                hasAction = true;
            } else {
                reject(L, vm, site, "unknown placement atColumnCount field");
            }
        });
        if (!policy.at_column_count || !hasAction) {
            reject(L, vm, site, "placement atColumnCount requires count and action");
        }
    }

    void readNiri(omni_config_placement_policy &policy) {
        fields(-1, "placement niri expects a table", [&](std::string_view key) {
            if (key == "otherwise") {
                policy.otherwise = action();
                policy.has_niri = true;
            } else if (key == "atColumnCount") {
                readAtColumnCount(policy);
            } else {
                reject(L, vm, site, "unknown placement niri field");
            }
        });
        if (!policy.has_niri) {
            reject(L, vm, site, "placement niri requires otherwise");
        }
    }

    omni_config_placement_policy read() {
        omni_config_placement_policy policy{};
        fields(1, "omniwm.placement expects one policy table", [&](std::string_view key) {
            if (key == "match") {
                readMatch(policy);
            } else if (key == "workspace") {
                policy.workspace = name();
            } else if (key == "niri") {
                readNiri(policy);
            } else {
                reject(L, vm, site, "unknown placement policy field");
            }
        });
        if (!policy.workspace.data && !policy.has_niri) {
            reject(L, vm, site, "placement needs a workspace or niri action");
        }
        return policy;
    }
};

int addFocusPolicy(lua_State *L) {
    ConfigVM &vm = declarations(L);
    const auto site = declarationSite(L, vm);
    if (vm.invoking) {
        reject(L, vm, site, "omniwm.focusPolicy is only available while loading the config");
    }
    if (!vm.callbacks.focus || lua_gettop(L) != 1) {
        reject(L, vm, site, "omniwm.focusPolicy expects one policy table");
    }
    if (vm.focusPolicies >= OMNI_CONFIG_FOCUS_POLICY_LIMIT) {
        reject(L, vm, site, "config focus policy limit exceeded");
    }
    PolicyParser parser{L, vm, site};
    omni_config_focus_policy policy{};
    parser.fields(1, "focusPolicy expects a table", [&](std::string_view key) {
        if (key == "match") {
            parser.fields(-1, "focusPolicy match expects a table", [&](std::string_view field) {
                if (field != "bundleId") {
                    reject(L, vm, site, "unknown focusPolicy match field");
                }
                policy.bundle_id = parser.name("focusPolicy bundle IDs");
            });
            if (!policy.bundle_id.data) {
                reject(L, vm, site, "focusPolicy match requires bundleId");
            }
        } else if (key == "keepAppActiveAfterLastWindow") {
            if (!lua_isboolean(L, -1)) {
                reject(L, vm, site, "keepAppActiveAfterLastWindow expects a boolean");
            }
            policy.has_keep = true;
            policy.keep = lua_toboolean(L, -1);
        } else {
            reject(L, vm, site, "unknown focusPolicy field");
        }
    });
    if (!policy.has_keep) {
        reject(L, vm, site, "focusPolicy requires an action");
    }
    if (!vm.callbacks.focus(vm.context, &policy)) {
        reject(L, vm, site, "invalid focus policy");
    }
    ++vm.focusPolicies;
    return 0;
}

int addPlacement(lua_State *L) {
    ConfigVM &vm = declarations(L);
    const auto site = declarationSite(L, vm);
    if (vm.invoking) {
        reject(L, vm, site, "omniwm.placement is only available while loading the config");
    }
    if (!vm.callbacks.placement || lua_gettop(L) != 1) {
        reject(L, vm, site, "omniwm.placement expects one policy table");
    }
    if (vm.placements == OMNI_CONFIG_PLACEMENT_LIMIT) {
        reject(L, vm, site, "config placement limit exceeded");
    }
    const auto policy = PlacementParser{{L, vm, site}}.read();
    if (!vm.callbacks.placement(vm.context, &policy)) {
        reject(L, vm, site, "invalid placement declaration");
    }
    ++vm.placements;
    return 0;
}

constexpr std::string_view gatherAction = "gather";
constexpr std::string_view gatherDefaultReach = "workspace";

bool stageGather(lua_State *L, ConfigVM &vm, omni_config_location site, int top) {
    static_assert(OMNI_CONFIG_GATHER_LIMIT == 64, "the gather message names the limit");
    if (top > 4) {
        reject(L, vm, site, "gather expects a list of window IDs and an optional reach");
    }
    const int length = lua_objlen(L, 3);
    if (length < 1 || length > static_cast<int>(OMNI_CONFIG_GATHER_LIMIT)) {
        reject(L, vm, site, "gather expects between 1 and 64 window IDs");
    }
    std::array<omni_config_span, OMNI_CONFIG_GATHER_LIMIT + 2> words;
    words[0] = token(L, vm, 2, site);
    words[1] = lua_isnoneornil(L, 4) ? omni_config_span{gatherDefaultReach.data(), gatherDefaultReach.size()}
                                     : token(L, vm, 4, site);
    int count = 0;
    lua_pushnil(L);
    while (lua_next(L, 3)) {
        const double key = lua_type(L, -2) == LUA_TNUMBER ? lua_tonumber(L, -2) : 0;
        if (!(key >= 1 && key <= length && key == static_cast<int>(key))) {
            reject(L, vm, site, "gather expects an array of window IDs");
        }
        words[static_cast<int>(key) + 1] = token(L, vm, -1, site);
        count++;
        lua_pop(L, 1);
    }
    if (count != length) {
        reject(L, vm, site, "gather expects an array without holes");
    }
    return vm.callbacks.window(vm.context, words.data(), static_cast<size_t>(length + 2), 0, nullptr, 0, site,
        vm.failure, sizeof vm.failure);
}

constexpr size_t dwindleNodeLimit = 2 * OMNI_CONFIG_DWINDLE_MEMBER_LIMIT - 1;
constexpr std::array dwindleOrientations{"horizontal", "vertical"};
static_assert(OMNI_CONFIG_DWINDLE_VERTICAL + 1 == dwindleOrientations.size());

void onlyFields(lua_State *L, ConfigVM &vm, omni_config_location site, int table,
    std::initializer_list<std::string_view> names, const char *message) {
    lua_pushnil(L);
    while (lua_next(L, table)) {
        size_t length = 0;
        const char *key = lua_type(L, -2) == LUA_TSTRING ? lua_tolstring(L, -2, &length) : nullptr;
        if (!key || std::find(names.begin(), names.end(), std::string_view(key, length)) == names.end()) {
            reject(L, vm, site, message);
        }
        lua_pop(L, 1);
    }
}

int arrayLength(lua_State *L, ConfigVM &vm, omni_config_location site, int table, size_t limit,
    const char *limitMessage, const char *message) {
    const int length = lua_objlen(L, table);
    if (static_cast<size_t>(length) > limit) {
        reject(L, vm, site, limitMessage);
    }
    int count = 0;
    lua_pushnil(L);
    while (lua_next(L, table)) {
        const double key = lua_type(L, -2) == LUA_TNUMBER ? lua_tonumber(L, -2) : 0;
        if (!(key >= 1 && key <= length && key == static_cast<int>(key))) {
            reject(L, vm, site, message);
        }
        count++;
        lua_pop(L, 1);
    }
    if (count != length) {
        reject(L, vm, site, message);
    }
    return length;
}

template <size_t Size>
uint8_t wordIndex(lua_State *L, ConfigVM &vm, omni_config_location site, const std::array<const char *, Size> &words,
    const char *message) {
    const auto word = token(L, vm, -1, site);
    const auto match = std::find(words.begin(), words.end(), std::string_view(word.data, word.length));
    if (match == words.end()) {
        reject(L, vm, site, message);
    }
    return static_cast<uint8_t>(match - words.begin());
}

void readDwindleNode(lua_State *L, ConfigVM &vm, omni_config_location site, omni_config_dwindle_node &node,
    omni_config_span *members, size_t &memberCount) {
    const int table = lua_gettop(L);
    if (!lua_istable(L, table)) {
        reject(L, vm, site, "dwindle nodes must be tables");
    }
    lua_rawgetfield(L, table, "kind");
    const bool split = wordIndex(L, vm, site, std::array{"split", "leaf"}, "a dwindle node is a split or a leaf") == 0;
    lua_pop(L, 1);
    node = omni_config_dwindle_node{};
    if (split) {
        onlyFields(L, vm, site, table, {"kind", "orientation", "ratio"}, "a split has kind, orientation and ratio");
        node.kind = OMNI_CONFIG_DWINDLE_SPLIT;
        lua_rawgetfield(L, table, "orientation");
        node.orientation = wordIndex(L, vm, site, dwindleOrientations, "orientation is horizontal or vertical");
        lua_pop(L, 1);
        lua_rawgetfield(L, table, "ratio");
        if (lua_type(L, -1) != LUA_TNUMBER) {
            reject(L, vm, site, "a split's ratio is a number");
        }
        node.ratio = lua_tonumber(L, -1);
        lua_pop(L, 1);
        return;
    }
    onlyFields(L, vm, site, table, {"kind", "members", "active"}, "a leaf has kind, members and active");
    node.kind = OMNI_CONFIG_DWINDLE_LEAF;
    lua_rawgetfield(L, table, "members");
    const int list = lua_gettop(L);
    if (!lua_istable(L, list)) {
        reject(L, vm, site, "a leaf's members are an array of window IDs");
    }
    constexpr const char *memberLimitMessage = "a dwindle tree has 1 to 256 windows per leaf and in all";
    const int length = arrayLength(L, vm, site, list, OMNI_CONFIG_DWINDLE_MEMBER_LIMIT - memberCount,
        memberLimitMessage, "a leaf's members are an array without holes");
    if (length < 1) {
        reject(L, vm, site, memberLimitMessage);
    }
    node.first_member = static_cast<uint16_t>(memberCount);
    node.member_count = static_cast<uint16_t>(length);
    for (int index = 1; index <= length; index++) {
        lua_rawgeti(L, list, index);
        members[memberCount++] = token(L, vm, -1, site);
        lua_pop(L, 1);
    }
    lua_pop(L, 1);
    lua_rawgetfield(L, table, "active");
    const double active = lua_type(L, -1) == LUA_TNUMBER ? lua_tonumber(L, -1) : 0;
    if (!(active >= 1 && active <= length && active == static_cast<int>(active))) {
        reject(L, vm, site, "a leaf's active is the position of one of its members");
    }
    node.active = static_cast<uint16_t>(active);
    lua_pop(L, 1);
}

bool stageDwindleReplace(lua_State *L, ConfigVM &vm, omni_config_location site, int top) {
    static_assert(OMNI_CONFIG_DWINDLE_MEMBER_LIMIT == 256, "the dwindle messages name the limit");
    if (!vm.callbacks.dwindle || top != 3 || lua_type(L, 2) != LUA_TSTRING || !lua_istable(L, 3)) {
        reject(L, vm, site, "omniwm.dispatch expects 'dwindle', 'replace' and one tree");
    }
    const auto action = token(L, vm, 2, site);
    if (std::string_view(action.data, action.length) != "replace") {
        reject(L, vm, site, "omniwm.dispatch expects 'dwindle', 'replace' and one tree");
    }
    if (vm.dwindleStaged) {
        reject(L, vm, site, "a callback replaces at most one dwindle tree");
    }
    onlyFields(L, vm, site, 3, {"workspaceId", "revision", "preselect", "nodes"},
        "a dwindle tree has workspaceId, revision, preselect and nodes");
    omni_config_dwindle_tree tree{};
    lua_rawgetfield(L, 3, "workspaceId");
    tree.workspace_id = token(L, vm, -1, site);
    lua_pop(L, 1);
    lua_rawgetfield(L, 3, "revision");
    tree.revision = token(L, vm, -1, site);
    lua_pop(L, 1);
    lua_rawgetfield(L, 3, "preselect");
    tree.preselect = lua_isnil(L, -1)
        ? 0
        : wordIndex(L, vm, site, dwindleDirections, "preselect is left, right, up or down") + 1;
    lua_pop(L, 1);
    lua_rawgetfield(L, 3, "nodes");
    const int list = lua_gettop(L);
    if (!lua_istable(L, list)) {
        reject(L, vm, site, "a dwindle tree's nodes are an array");
    }
    const int length = arrayLength(L, vm, site, list, dwindleNodeLimit, "a dwindle tree has at most 511 nodes",
        "a dwindle tree's nodes are an array without holes");
    std::array<omni_config_dwindle_node, dwindleNodeLimit> nodes;
    std::array<omni_config_span, OMNI_CONFIG_DWINDLE_MEMBER_LIMIT> members;
    size_t memberCount = 0;
    for (int index = 1; index <= length; index++) {
        lua_rawgeti(L, list, index);
        readDwindleNode(L, vm, site, nodes[index - 1], members.data(), memberCount);
        lua_pop(L, 1);
    }
    tree.nodes = nodes.data();
    tree.node_count = static_cast<size_t>(length);
    tree.members = members.data();
    tree.member_count = memberCount;
    const bool staged = vm.callbacks.dwindle(vm.context, &tree, site, vm.failure, sizeof vm.failure);
    lua_pop(L, 1);
    vm.dwindleStaged = staged;
    return staged;
}

constexpr size_t maximumWorkspaceOptions = 4;

omni_config_field workspaceTarget(lua_State *L, ConfigVM &vm, omni_config_location site) {
    omni_config_field target{};
    switch (lua_type(L, 3)) {
    case LUA_TSTRING:
        target.kind = OMNI_CONFIG_STRING;
        target.string_value = token(L, vm, 3, site);
        break;
    case LUA_TNUMBER:
        target.kind = OMNI_CONFIG_NUMBER;
        target.number_value = static_cast<double>(integerSelector(L, vm, 3, site));
        break;
    case LUA_TTABLE: {
        std::array<omni_config_field, 2> fields;
        const size_t count = readFields(L, vm, 3, site, fields.data(), fields.size(),
            {"a workspace target table takes only id", "a workspace id must be a string"});
        if (count != 1 || std::string_view(fields[0].name.data, fields[0].name.length) != "id"
            || fields[0].kind != OMNI_CONFIG_STRING) {
            reject(L, vm, site, "a workspace target table takes only id, a workspace ID string");
        }
        target = fields[0];
        break;
    }
    default:
        reject(L, vm, site, "a workspace target is a name, a workspace number or { id = ... }");
    }
    return target;
}

bool stageWorkspace(lua_State *L, ConfigVM &vm, omni_config_location site, int top) {
    if (!vm.callbacks.workspace || top < 3 || top > 5) {
        reject(L, vm, site, "omniwm.dispatch expects 'workspace', an action, a workspace and any action arguments");
    }
    omni_config_workspace_request request{};
    request.action = token(L, vm, 2, site);
    request.target = workspaceTarget(L, vm, site);
    if (top >= 4) {
        switch (lua_type(L, 4)) {
        case LUA_TSTRING:
            request.argument.kind = OMNI_CONFIG_STRING;
            request.argument.string_value = token(L, vm, 4, site);
            break;
        case LUA_TNUMBER:
            request.argument.kind = OMNI_CONFIG_NUMBER;
            request.argument.number_value = lua_tonumber(L, 4);
            chargeTokenBytes(L, vm, sizeof request.argument.number_value, site);
            break;
        default:
            reject(L, vm, site, "a workspace action argument is a string or a number");
        }
        request.has_argument = true;
    }
    std::array<omni_config_field, maximumWorkspaceOptions> options;
    if (top == 5) {
        if (!lua_istable(L, 5)) {
            reject(L, vm, site, "workspace action options are a table");
        }
        request.option_count = readFields(L, vm, 5, site, options.data(), options.size(),
            {"too many workspace action options", "workspace action options must be strings, numbers or booleans"});
        request.options = options.data();
    }
    return vm.callbacks.workspace(vm.context, &request, site, vm.failure, sizeof vm.failure);
}

bool stageRuleApply(lua_State *L, ConfigVM &vm, omni_config_location site, int top) {
    if (!vm.callbacks.rule_apply || top < 2 || top > 3) {
        reject(L, vm, site, "omniwm.dispatch expects 'rule', 'apply' and an optional target");
    }
    const auto action = token(L, vm, 2, site);
    if (std::string_view(action.data, action.length) != "apply") {
        reject(L, vm, site, "the only rule action is 'apply'");
    }
    if (top == 2 || lua_isnil(L, 3)) {
        return vm.callbacks.rule_apply(vm.context, nullptr, site, vm.failure, sizeof vm.failure);
    }
    constexpr const char *targetMessage = "a rule target takes exactly one field: windowId or pid";
    if (!lua_istable(L, 3)) {
        reject(L, vm, site, targetMessage);
    }
    omni_config_field target;
    const size_t count = readFields(L, vm, 3, site, &target, 1,
        {targetMessage, "a rule target needs a window ID string or a positive integer PID"});
    if (count != 1) {
        reject(L, vm, site, targetMessage);
    }
    return vm.callbacks.rule_apply(vm.context, &target, site, vm.failure, sizeof vm.failure);
}

bool stageShellControl(lua_State *L, ConfigVM &vm, omni_config_location site, int top) {
    if (!vm.callbacks.shell_control || top < 3 || top > 5) {
        reject(L, vm, site, "omniwm.dispatch expects 'shell', an action and its arguments");
    }
    std::array<omni_config_span, 4> words;
    words[0] = token(L, vm, 2, site);
    if (top == 5 && lua_isnil(L, top)
        && std::string_view(words[0].data, words[0].length) == "trigger") {
        --top;
    }
    for (int index = 3; index <= top; ++index) {
        words[index - 2] = token(L, vm, index, site);
    }
    return vm.callbacks.shell_control(vm.context, words.data(), top - 1, site, vm.failure, sizeof vm.failure);
}

[[noreturn]] void rejectBatchRow(lua_State *L, ConfigVM &vm, omni_config_location site, int index,
    const char *reason) {
    char message[OMNI_CONFIG_ERROR_CAPACITY];
    std::snprintf(message, sizeof message, "batch row %d: %s", index, reason);
    reject(L, vm, site, message);
}

void chargeBatchTokenBytes(lua_State *L, ConfigVM &vm, omni_config_location site, int index, size_t count) {
    if (count > OMNI_CONFIG_BYTE_LIMIT - vm.tokenBytes) {
        rejectBatchRow(L, vm, site, index, "the command byte limit is exceeded");
    }
    chargeTokenBytes(L, vm, count, site);
}

omni_config_span batchString(lua_State *L, ConfigVM &vm, omni_config_location site, int table, int index,
    const char *field, bool optional = false) {
    lua_rawgetfield(L, table, field);
    omni_config_span value{};
    if (lua_type(L, -1) == LUA_TSTRING) {
        value.data = lua_tolstring(L, -1, &value.length);
        chargeBatchTokenBytes(L, vm, site, index, value.length);
    } else if (!optional || !lua_isnil(L, -1)) {
        char reason[sizeof "fromWorkspaceId must be a string"];
        std::snprintf(reason, sizeof reason, "%s must be a string", field);
        rejectBatchRow(L, vm, site, index, reason);
    }
    lua_pop(L, 1);
    return value;
}

omni_config_batch_row readBatchRow(lua_State *L, ConfigVM &vm, omni_config_location site, int index) {
    const int table = lua_gettop(L);
    if (!lua_istable(L, table)) {
        rejectBatchRow(L, vm, site, index, "expected a row table");
    }
    const auto action = batchString(L, vm, site, table, index, "action");
    const std::string_view actionName(action.data, action.length);
    const bool moves = actionName == "move-to-workspace";
    if (!moves && actionName != "place-in-own-column") {
        rejectBatchRow(L, vm, site, index, "action must be move-to-workspace or place-in-own-column");
    }
    const std::string_view argument = moves ? "workspaceId" : "slot";
    lua_pushnil(L);
    while (lua_next(L, table)) {
        size_t length = 0;
        const char *key = lua_type(L, -2) == LUA_TSTRING ? lua_tolstring(L, -2, &length) : nullptr;
        const std::string_view name = key ? std::string_view(key, length) : std::string_view{};
        if (name != "action" && name != "id" && name != "fromWorkspaceId" && name != argument) {
            rejectBatchRow(L, vm, site, index, "unexpected row field");
        }
        lua_pop(L, 1);
    }
    omni_config_batch_row row{};
    row.window_id = batchString(L, vm, site, table, index, "id");
    row.from_workspace_id = batchString(L, vm, site, table, index, "fromWorkspaceId", true);
    if (moves) {
        row.action = OMNI_CONFIG_BATCH_MOVE_TO_WORKSPACE;
        row.workspace_id = batchString(L, vm, site, table, index, "workspaceId");
    } else {
        row.action = OMNI_CONFIG_BATCH_PLACE_IN_OWN_COLUMN;
        lua_rawgetfield(L, table, "slot");
        const double slot = lua_type(L, -1) == LUA_TNUMBER ? lua_tonumber(L, -1) : 0;
        if (!(slot >= 1 && slot <= OMNI_CONFIG_MAX_SAFE_INTEGER) || std::trunc(slot) != slot) {
            rejectBatchRow(L, vm, site, index, "slot must be a positive safe integer");
        }
        chargeBatchTokenBytes(L, vm, site, index, sizeof slot);
        row.slot = static_cast<uint64_t>(slot);
        lua_pop(L, 1);
    }
    return row;
}

[[clang::noinline]] int dispatchBatch(lua_State *L, ConfigVM &vm, omni_config_location site, int top) {
    static_assert(OMNI_CONFIG_COMMAND_LIMIT == 64, "the batch message names the limit");
    if (!vm.callbacks.batch || top != 2 || !lua_istable(L, 2)) {
        reject(L, vm, site, "omniwm.dispatch expects 'batch' and a dense list of rows");
    }
    const int length = lua_objlen(L, 2);
    if (static_cast<size_t>(length) > OMNI_CONFIG_COMMAND_LIMIT) {
        reject(L, vm, site, "batch has at most 64 rows");
    }
    if (static_cast<size_t>(length) > OMNI_CONFIG_COMMAND_LIMIT - vm.commands) {
        reject(L, vm, site, "batch exceeds the callback command limit");
    }
    lua_pushnil(L);
    while (lua_next(L, 2)) {
        const double key = lua_type(L, -2) == LUA_TNUMBER ? lua_tonumber(L, -2) : 0;
        if (!(key >= 1 && key <= length && key == static_cast<int>(key))) {
            if (key > length && key <= OMNI_CONFIG_COMMAND_LIMIT && std::trunc(key) == key) {
                rejectBatchRow(L, vm, site, static_cast<int>(key), "batch rows must use consecutive indices");
            }
            reject(L, vm, site, "batch rows must use consecutive indices starting at one");
        }
        lua_pop(L, 1);
    }
    if (length == 0) {
        return 0;
    }
    std::array<omni_config_batch_row, OMNI_CONFIG_COMMAND_LIMIT> rows;
    for (int index = 1; index <= length; ++index) {
        lua_rawgeti(L, 2, index);
        rows[index - 1] = readBatchRow(L, vm, site, index);
        lua_pop(L, 1);
    }
    if (!vm.callbacks.batch(vm.context, rows.data(), static_cast<size_t>(length), site, vm.failure, sizeof vm.failure)) {
        reject(L, vm, site, vm.failure[0] ? vm.failure : "invalid batch");
    }
    vm.commands += static_cast<unsigned>(length);
    return 0;
}

int dispatchAction(lua_State *L) {
    ConfigVM &vm = declarations(L);
    auto site = declarationSite(L, vm);
    if (!vm.invoking || !vm.callbacks.dispatch) {
        reject(L, vm, site, "omniwm.dispatch is only available in a callback");
    }
    const int top = lua_gettop(L);
    const bool named = lua_type(L, 1) == LUA_TSTRING;
    if (vm.commands == OMNI_CONFIG_COMMAND_LIMIT) {
        size_t length = 0;
        const char *name = named ? lua_tolstring(L, 1, &length) : nullptr;
        if (!name || std::string_view(name, length) != "batch") {
            reject(L, vm, site, "callback command limit exceeded");
        }
    }
    const auto prefix = named ? token(L, vm, 1, site) : omni_config_span{};
    const std::string_view kind(prefix.data, prefix.length);
    if (named && kind == "batch") {
        return dispatchBatch(L, vm, site, top);
    }
    bool staged = false;
    if (named && kind == "mark") {
        if (!vm.callbacks.mark || top != 3) {
            reject(L, vm, site, "omniwm.dispatch expects 'mark', an action and a mark name");
        }
        const auto action = token(L, vm, 2, site);
        const auto name = token(L, vm, 3, site);
        staged = vm.callbacks.mark(vm.context, action, name, site, vm.failure, sizeof vm.failure);
    } else if (named && kind == "workspace") {
        staged = stageWorkspace(L, vm, site, top);
    } else if (named && kind == "rule") {
        staged = stageRuleApply(L, vm, site, top);
    } else if (named && kind == "shell") {
        staged = stageShellControl(L, vm, site, top);
    } else if (named && kind == "dwindle") {
        staged = stageDwindleReplace(L, vm, site, top);
    } else if (named && top >= 3 && lua_istable(L, 3) && lua_type(L, 2) == LUA_TSTRING) {
        const auto action = token(L, vm, 2, site);
        if (!vm.callbacks.window || kind != "window" || std::string_view(action.data, action.length) != gatherAction) {
            reject(L, vm, site, "omniwm.dispatch takes a list of window IDs only for 'window', 'gather'");
        }
        staged = stageGather(L, vm, site, top);
    } else if (named) {
        const bool tableDestination = top == 4 && lua_istable(L, 4);
        const int count = top - 1 - (tableDestination ? 1 : 0);
        std::array<omni_config_span, LUA_MINSTACK> words;
        if (!vm.callbacks.window || kind != "window" || count < 2 || static_cast<size_t>(count) > words.size()) {
            reject(L, vm, site, "omniwm.dispatch expects 'window', an action, a window ID and any action arguments");
        }
        const bool indexed = count == 3 && lua_type(L, 4) == LUA_TNUMBER;
        const int textCount = count - indexed;
        for (int i = 0; i < textCount; i++) {
            words[i] = token(L, vm, i + 2, site);
        }
        if (std::string_view(words[0].data, words[0].length) == gatherAction) {
            reject(L, vm, site, "gather expects a list of window IDs");
        }
        std::array<omni_config_field, maximumDestinationFields> destination;
        const size_t fields = tableDestination
            ? readFields(L, vm, 4, site, destination.data(), destination.size(),
                {"too many fields in a window table",
                    "window table fields must be strings, numbers or booleans"})
            : 0;
        const uint64_t selector = indexed ? integerSelector(L, vm, 4, site) : 0;
        staged = vm.callbacks.window(vm.context, words.data(), textCount, selector,
            tableDestination ? destination.data() : nullptr, fields, site, vm.failure, sizeof vm.failure);
    } else {
        const auto *action = static_cast<const uint32_t *>(lua_touserdatatagged(L, 1, actionTag));
        if (lua_gettop(L) != 1 || !action) {
            reject(L, vm, site, "omniwm.dispatch expects one native action");
        }
        staged = vm.callbacks.dispatch(vm.context, *action, site, vm.failure, sizeof vm.failure);
    }
    if (!staged) {
        reject(L, vm, site, vm.failure[0] ? vm.failure : "invalid callback action");
    }
    vm.commands++;
    return 0;
}

size_t readArguments(lua_State *L, ConfigVM &vm, omni_config_location site, omni_config_span *words) {
    if (!lua_istable(L, 1)) {
        reject(L, vm, site, "launch expects an array of strings");
    }
    const int length = lua_objlen(L, 1);
    if (length < 1 || length > static_cast<int>(OMNI_CONFIG_ARGC_LIMIT)) {
        reject(L, vm, site, "launch needs an executable and a bounded number of arguments");
    }
    int count = 0;
    size_t bytes = 0;
    lua_pushnil(L);
    while (lua_next(L, 1)) {
        double key = lua_type(L, -2) == LUA_TNUMBER ? lua_tonumber(L, -2) : 0;
        if (!(key >= 1 && key <= length && key == static_cast<int>(key))) {
            reject(L, vm, site, "launch expects consecutive array indices starting at one");
        }
        auto value = token(L, vm, -1, site);
        if (value.length > OMNI_CONFIG_ARG_BYTE_LIMIT || value.length > OMNI_CONFIG_ARGV_BYTE_LIMIT - bytes ||
            std::memchr(value.data, 0, value.length)) {
            reject(L, vm, site, "launch arguments exceed the byte limit or contain a NUL");
        }
        words[static_cast<int>(key) - 1] = value;
        bytes += value.length;
        count++;
        lua_pop(L, 1);
    }
    if (count != length) {
        reject(L, vm, site, "launch expects an array without holes");
    }
    const std::string_view executable(words[0].data, words[0].length);
    if (executable.empty() || (executable.front() != '/' && executable.find('/') != executable.npos)) {
        reject(L, vm, site, "launch needs an absolute executable path or a bare program name");
    }
    return static_cast<size_t>(count);
}

int stageLaunchCapture(lua_State *L, ConfigVM &vm, omni_config_location site) {
    if (!vm.callbacks.launch_capture || lua_gettop(L) > 3 || !lua_isfunction(L, 2)) {
        reject(L, vm, site, "omniwm.launch expects argv, a result callback, and optional reads");
    }
    if (vm.commands == OMNI_CONFIG_COMMAND_LIMIT) {
        reject(L, vm, site, "callback command limit exceeded");
    }
    std::array<omni_config_span, OMNI_CONFIG_ARGC_LIMIT> words;
    const size_t count = readArguments(L, vm, site, words.data());
    const auto options = callbackOptions(L, vm, site, false, true);
    const uint32_t identity = vm.launchCallbacks.reserve(L, site, options.reads);
    if (!identity) {
        reject(L, vm, site, "could not reserve a launch result callback");
    }
    if (!vm.callbacks.launch_capture(vm.context, words.data(), count, identity, options.reads,
        site, vm.failure, sizeof vm.failure)) {
        reject(L, vm, site, vm.failure[0] ? vm.failure : "invalid program launch");
    }
    ++vm.commands;
    return 0;
}

template<omni_config_effect_kind kind, bool build>
int nativeEffect(lua_State *L) {
    ConfigVM &vm = declarations(L);
    auto site = declarationSite(L, vm);
    if constexpr (!build) {
        if (!vm.invoking) {
            constexpr const char *guide = kind == OMNI_CONFIG_OPEN_APP ? "during config load, use omniwm.act.openApp to build an action" :
                kind == OMNI_CONFIG_RUN_PROGRAM ? "during config load, use omniwm.act.launch to build an action" :
                "during config load, use omniwm.act.notify to build an action";
            reject(L, vm, site, guide);
        }
        if constexpr (kind == OMNI_CONFIG_RUN_PROGRAM) {
            if (lua_gettop(L) > 1) {
                return stageLaunchCapture(L, vm, site);
            }
        }
    }
    if (!vm.callbacks.effect || lua_gettop(L) != 1) {
        reject(L, vm, site, "expected one argument to the action");
    }
    if (build ? vm.actions == OMNI_CONFIG_DECLARATION_LIMIT : vm.commands == OMNI_CONFIG_COMMAND_LIMIT) {
        reject(L, vm, site, build ? "config action limit exceeded" : "callback command limit exceeded");
    }
    std::array<omni_config_span, kind == OMNI_CONFIG_RUN_PROGRAM ? OMNI_CONFIG_ARGC_LIMIT : 1> words;
    size_t count = 1;
    if constexpr (kind == OMNI_CONFIG_RUN_PROGRAM) {
        count = readArguments(L, vm, site, words.data());
    } else {
        constexpr size_t limit = kind == OMNI_CONFIG_OPEN_APP ? OMNI_CONFIG_BUNDLE_BYTE_LIMIT : OMNI_CONFIG_NOTICE_BYTE_LIMIT;
        const auto word = token(L, vm, 1, site);
        if (!word.length || word.length > limit || std::memchr(word.data, 0, word.length)) {
            reject(L, vm, site, kind == OMNI_CONFIG_OPEN_APP ? "invalid or overlong bundle ID" : "invalid or overlong notice text");
        }
        words[0] = word;
    }
    auto *action = build ? static_cast<uint32_t *>(lua_newuserdatatagged(L, sizeof(uint32_t), actionTag)) : nullptr;
    if (!vm.callbacks.effect(vm.context, kind, words.data(), count, site, action, vm.failure, sizeof vm.failure)) {
        reject(L, vm, site, vm.failure[0] ? vm.failure : "invalid action");
    }
    if constexpr (build) {
        vm.actions++;
        return 1;
    } else {
        vm.commands++;
        return 0;
    }
}

int writeConfigLog(lua_State *L) {
    ConfigVM &vm = declarations(L);
    auto site = declarationSite(L, vm);
    if (!vm.callbacks.log || vm.logs >= OMNI_CONFIG_COMMAND_LIMIT) {
        reject(L, vm, site, "config log limit exceeded");
    }
    vm.logs++;
    std::array<char, OMNI_CONFIG_ERROR_CAPACITY> message;
    size_t size = 0;
    int count = lua_gettop(L);
    for (int i = 1; i <= count; i++) {
        if (i > 1) {
            if (size == message.size()) {
                reject(L, vm, site, "config log message is too long");
            }
            message[size++] = '\t';
        }
        size_t length;
        const char *value = luaL_tolstring(L, i, &length);
        if (length > message.size() - size) {
            reject(L, vm, site, "config log message is too long");
        }
        std::memcpy(message.data() + size, value, length);
        size += length;
        lua_pop(L, 1);
    }
    vm.callbacks.log(vm.context, {message.data(), size}, site);
    return 0;
}

void requireStore(lua_State *L, ConfigVM &vm, omni_config_location site) {
    if (!vm.invoking || !vm.callbacks.store.get || !vm.callbacks.store.set || !vm.callbacks.store.clear) {
        reject(L, vm, site, "omniwm.store is only available in a callback");
    }
    vm.storeUsed = true;
}

void countStoreWrite(lua_State *L, ConfigVM &vm, omni_config_location site) {
    if (vm.storeWrites == OMNI_CONFIG_STORE_WRITE_LIMIT) {
        std::snprintf(vm.failure, sizeof vm.failure, "a callback changes the store at most %u times",
            OMNI_CONFIG_STORE_WRITE_LIMIT);
        reject(L, vm, site, vm.failure);
    }
    vm.storeWrites++;
}

omni_config_span storeKey(lua_State *L, ConfigVM &vm, omni_config_location site) {
    if (lua_type(L, 1) != LUA_TSTRING) {
        reject(L, vm, site, "store keys must be strings");
    }
    omni_config_span key;
    key.data = lua_tolstring(L, 1, &key.length);
    return key;
}

static_assert(OMNI_CONFIG_STORE_STRING_LIMIT <= UINT16_MAX && OMNI_CONFIG_STORE_KEY_LENGTH <= UINT16_MAX);
static_assert(OMNI_CONFIG_STORE_LIST_LIMIT <= UINT8_MAX);
static_assert(OMNI_CONFIG_STORE_WIRE_LIMIT >= 5 * OMNI_CONFIG_STORE_BYTE_LIMIT);
static_assert(sizeof(double) == sizeof(uint64_t) && std::numeric_limits<double>::is_iec559);

constexpr int storeStackSlots = 2 * OMNI_CONFIG_STORE_DEPTH_LIMIT + 2;

void prepareStoreWire(lua_State *L, ConfigVM &vm, omni_config_location site) {
    if (!lua_checkstack(L, storeStackSlots)) {
        reject(L, vm, site, "store values exceed the Lua stack limit");
    }
    if (vm.storeBytes.empty()) {
        vm.storeBytes.resize(OMNI_CONFIG_STORE_WIRE_LIMIT);
    }
}

void checkStoreInterrupt(lua_State *L) {
    if (auto interrupt = __atomic_load_n(&lua_callbacks(L)->interrupt, __ATOMIC_RELAXED)) {
        interrupt(L, -1);
    }
}

class StoreWireWriter {
public:
    StoreWireWriter(lua_State *L, ConfigVM &vm, omni_config_location site) : L(L), vm(vm), site(site) {}

    omni_config_span encode(int index) {
        writeValue(index, 0);
        return {vm.storeBytes.data(), size};
    }

private:
    struct Shape {
        uint8_t tag = OMNI_CONFIG_STORE_TABLE;
        uint8_t count = 0;
    };

    lua_State *L;
    ConfigVM &vm;
    omni_config_location site;
    size_t size = 0;
    std::array<const void *, OMNI_CONFIG_STORE_DEPTH_LIMIT> ancestors{};

    char *append(size_t length) {
        if (length > vm.storeBytes.size() - size) {
            std::snprintf(vm.failure, sizeof vm.failure, "store value exceeds the %u-byte wire limit",
                OMNI_CONFIG_STORE_WIRE_LIMIT);
            reject(L, vm, site, vm.failure);
        }
        char *bytes = vm.storeBytes.data() + size;
        size += length;
        return bytes;
    }

    template<typename UInt>
    void write(UInt value) {
        auto *bytes = reinterpret_cast<uint8_t *>(append(sizeof value));
        for (size_t i = 0; i < sizeof value; i++) {
            bytes[i] = static_cast<uint8_t>(value >> (8 * i));
        }
    }

    void writeText(int index, bool key) {
        size_t length = 0;
        const char *text = lua_tolstring(L, index, &length);
        if (key && (length == 0 || length > OMNI_CONFIG_STORE_KEY_LENGTH)) {
            std::snprintf(vm.failure, sizeof vm.failure, "Store keys need 1 to %u letters, digits, '.', '_' or '-'.",
                OMNI_CONFIG_STORE_KEY_LENGTH);
            reject(L, vm, site, vm.failure);
        }
        if (length > OMNI_CONFIG_STORE_STRING_LIMIT) {
            std::snprintf(vm.failure, sizeof vm.failure, "store strings are at most %u bytes",
                OMNI_CONFIG_STORE_STRING_LIMIT);
            reject(L, vm, site, vm.failure);
        }
        write(static_cast<uint16_t>(length));
        std::memcpy(append(length), text, length);
    }

    [[noreturn]] void rejectShape() const {
        reject(L, vm, site, "store tables need string keys or consecutive integer keys starting at 1");
    }

    Shape shapeOf(int index) {
        Shape shape;
        int maximumIndex = 0;
        for (int next = 0;;) {
            next = lua_rawiter(L, index, next);
            checkStoreInterrupt(L);
            if (next < 0) { break; }
            if (shape.count == OMNI_CONFIG_STORE_LIST_LIMIT) {
                std::snprintf(vm.failure, sizeof vm.failure, "store lists and tables hold at most %u entries",
                    OMNI_CONFIG_STORE_LIST_LIMIT);
                reject(L, vm, site, vm.failure);
            }
            uint8_t tag = OMNI_CONFIG_STORE_TABLE;
            switch (lua_type(L, -2)) {
            case LUA_TNUMBER: {
                const double key = lua_tonumber(L, -2);
                if (!(key >= 1 && key <= OMNI_CONFIG_STORE_LIST_LIMIT && key == std::trunc(key))) { rejectShape(); }
                maximumIndex = std::max(maximumIndex, static_cast<int>(key));
                tag = OMNI_CONFIG_STORE_LIST;
                break;
            }
            case LUA_TSTRING:
                break;
            default:
                rejectShape();
            }
            if (shape.count && shape.tag != tag) { rejectShape(); }
            shape.tag = tag;
            shape.count++;
            lua_pop(L, 2);
        }
        if (shape.tag == OMNI_CONFIG_STORE_LIST && maximumIndex != shape.count) { rejectShape(); }
        return shape;
    }

    void writeTable(int index, size_t depth) {
        if (depth == ancestors.size()) {
            std::snprintf(vm.failure, sizeof vm.failure, "store tables are at most %u levels deep",
                OMNI_CONFIG_STORE_DEPTH_LIMIT);
            reject(L, vm, site, vm.failure);
        }
        index = lua_absindex(L, index);
        const auto end = ancestors.begin() + depth;
        const auto identity = lua_topointer(L, index);
        if (std::find(ancestors.begin(), end, identity) != end) {
            reject(L, vm, site, "store tables must be acyclic");
        }
        ancestors[depth] = identity;
        const auto shape = shapeOf(index);
        write(shape.tag);
        write(shape.count);
        if (shape.tag == OMNI_CONFIG_STORE_LIST) {
            for (int child = 1; child <= shape.count; child++) {
                lua_rawgeti(L, index, child);
                writeValue(-1, depth + 1);
                lua_pop(L, 1);
            }
        } else {
            for (int next = 0; (next = lua_rawiter(L, index, next)) >= 0;) {
                writeText(-2, true);
                writeValue(-1, depth + 1);
                lua_pop(L, 2);
            }
        }
    }

    void writeValue(int index, size_t depth) {
        checkStoreInterrupt(L);
        switch (lua_type(L, index)) {
        case LUA_TBOOLEAN:
            write(static_cast<uint8_t>(lua_toboolean(L, index) ? OMNI_CONFIG_STORE_TRUE : OMNI_CONFIG_STORE_FALSE));
            return;
        case LUA_TNUMBER: {
            const double number = lua_tonumber(L, index);
            if (!std::isfinite(number)) { reject(L, vm, site, "store numbers must be finite"); }
            uint64_t bits;
            std::memcpy(&bits, &number, sizeof bits);
            write(static_cast<uint8_t>(OMNI_CONFIG_STORE_NUMBER));
            write(bits);
            return;
        }
        case LUA_TSTRING:
            write(static_cast<uint8_t>(OMNI_CONFIG_STORE_STRING));
            writeText(index, false);
            return;
        case LUA_TTABLE:
            writeTable(index, depth);
            return;
        default:
            reject(L, vm, site, "store values must be booleans, numbers, strings, lists or tables");
        }
    }
};

class StoreWireReader {
public:
    StoreWireReader(const char *bytes, size_t size) : bytes(bytes), remaining(size) {}

    bool push(lua_State *L) { return pushValue(L, 0) && remaining == 0; }

private:
    const char *bytes;
    size_t remaining;

    template<typename UInt>
    bool read(UInt &value) {
        if (remaining < sizeof value) { return false; }
        value = 0;
        for (size_t i = 0; i < sizeof value; i++) {
            value |= static_cast<UInt>(static_cast<uint8_t>(bytes[i])) << (8 * i);
        }
        bytes += sizeof value;
        remaining -= sizeof value;
        return true;
    }

    bool pushText(lua_State *L, bool key) {
        uint16_t length;
        if (!read(length) || length > remaining || (key && length == 0)
            || length > (key ? OMNI_CONFIG_STORE_KEY_LENGTH : OMNI_CONFIG_STORE_STRING_LIMIT)) {
            return false;
        }
        lua_pushlstring(L, bytes, length);
        bytes += length;
        remaining -= length;
        return true;
    }

    bool pushTable(lua_State *L, size_t depth, bool list) {
        uint8_t count;
        if (depth == OMNI_CONFIG_STORE_DEPTH_LIMIT || !read(count) || count > OMNI_CONFIG_STORE_LIST_LIMIT
            || (list && !count)) {
            return false;
        }
        lua_createtable(L, list ? count : 0, list ? 0 : count);
        for (int child = 1; child <= count; child++) {
            if ((!list && !pushText(L, true)) || !pushValue(L, depth + 1)) { return false; }
            if (list) { lua_rawseti(L, -2, child); } else { lua_rawset(L, -3); }
        }
        return true;
    }

    bool pushValue(lua_State *L, size_t depth) {
        checkStoreInterrupt(L);
        uint8_t tag;
        if (!read(tag)) { return false; }
        switch (tag) {
        case OMNI_CONFIG_STORE_FALSE:
        case OMNI_CONFIG_STORE_TRUE:
            lua_pushboolean(L, tag == OMNI_CONFIG_STORE_TRUE);
            return true;
        case OMNI_CONFIG_STORE_NUMBER: {
            uint64_t bits;
            if (!read(bits)) { return false; }
            double number;
            std::memcpy(&number, &bits, sizeof number);
            if (!std::isfinite(number)) { return false; }
            lua_pushnumber(L, number);
            return true;
        }
        case OMNI_CONFIG_STORE_STRING:
            return pushText(L, false);
        case OMNI_CONFIG_STORE_LIST:
        case OMNI_CONFIG_STORE_TABLE:
            return pushTable(L, depth, tag == OMNI_CONFIG_STORE_LIST);
        default:
            return false;
        }
    }
};

int storeGet(lua_State *L) {
    ConfigVM &vm = declarations(L);
    const auto site = declarationSite(L, vm);
    requireStore(L, vm, site);
    if (lua_gettop(L) != 1) {
        reject(L, vm, site, "omniwm.store.get expects a key");
    }
    const auto key = storeKey(L, vm, site);
    prepareStoreWire(L, vm, site);
    omni_config_store_read read{vm.storeBytes.data(), vm.storeBytes.size(), 0};
    if (!vm.callbacks.store.get(vm.context, key, &read, vm.failure, sizeof vm.failure)) {
        reject(L, vm, site, vm.failure[0] ? vm.failure : "invalid store read");
    }
    if (read.size == 0) {
        lua_pushnil(L);
    } else if (read.size > vm.storeBytes.size() || !StoreWireReader(vm.storeBytes.data(), read.size).push(L)) {
        reject(L, vm, site, "invalid store read");
    }
    return 1;
}

int storeSet(lua_State *L) {
    ConfigVM &vm = declarations(L);
    const auto site = declarationSite(L, vm);
    requireStore(L, vm, site);
    if (lua_gettop(L) != 2) {
        reject(L, vm, site, "omniwm.store.set expects a key and a value");
    }
    const auto key = storeKey(L, vm, site);
    if (lua_isnil(L, 2)) {
        countStoreWrite(L, vm, site);
        if (!vm.callbacks.store.clear(vm.context, &key, site, vm.failure, sizeof vm.failure)) {
            reject(L, vm, site, vm.failure[0] ? vm.failure : "invalid store write");
        }
        return 0;
    }
    prepareStoreWire(L, vm, site);
    const auto value = StoreWireWriter(L, vm, site).encode(2);
    countStoreWrite(L, vm, site);
    if (!vm.callbacks.store.set(vm.context, key, value, site, vm.failure, sizeof vm.failure)) {
        reject(L, vm, site, vm.failure[0] ? vm.failure : "invalid store write");
    }
    return 0;
}

int storeClear(lua_State *L) {
    ConfigVM &vm = declarations(L);
    const auto site = declarationSite(L, vm);
    requireStore(L, vm, site);
    const int count = lua_gettop(L);
    if (count > 1) {
        reject(L, vm, site, "omniwm.store.clear expects one key, or nothing to clear every key");
    }
    const auto key = count == 1 ? storeKey(L, vm, site) : omni_config_span{};
    countStoreWrite(L, vm, site);
    if (!vm.callbacks.store.clear(vm.context, count == 1 ? &key : nullptr, site, vm.failure, sizeof vm.failure)) {
        reject(L, vm, site, vm.failure[0] ? vm.failure : "invalid store write");
    }
    return 0;
}

template<bool build>
void installEffectFunctions(lua_State *L) {
    lua_pushcfunction(L, (nativeEffect<OMNI_CONFIG_OPEN_APP, build>), "openApp");
    lua_setfield(L, -2, "openApp");
    lua_pushcfunction(L, (nativeEffect<OMNI_CONFIG_RUN_PROGRAM, build>), "launch");
    lua_setfield(L, -2, "launch");
    lua_pushcfunction(L, (nativeEffect<OMNI_CONFIG_SHOW_NOTICE, build>), "notify");
    lua_setfield(L, -2, "notify");
}

void installConfig(lua_State *L) {
    for (lua_CFunction open : {luaopen_base, luaopen_table, luaopen_string, luaopen_math, luaopen_bit32, luaopen_utf8, luaopen_os}) {
        lua_pushcfunction(L, open, nullptr);
        lua_call(L, 0, 0);
    }
    for (const char *name : {"print", "getfenv", "setfenv"}) {
        lua_pushnil(L);
        lua_setglobal(L, name);
    }
    lua_pushcfunction(L, requireConfigModule, "require");
    lua_setglobal(L, "require");
    lua_createtable(L, 0, 14);
    lua_pushcfunction(L, addTimer, "timer");
    lua_setfield(L, -2, "timer");
    installCommands(L);
    lua_pushcfunction(L, namedFunction<false>, "command");
    lua_setfield(L, -2, "command");
    lua_pushcfunction(L, namedFunction<true>, "on");
    lua_setfield(L, -2, "on");
    installEffectFunctions<false>(L);
    lua_createtable(L, 0, 3);
    installEffectFunctions<true>(L);
    lua_setreadonly(L, -1, true);
    lua_setfield(L, -2, "act");
    lua_pushcfunction(L, addRule, "rule");
    lua_setfield(L, -2, "rule");
    lua_pushcfunction(L, addPlacement, "placement");
    lua_setfield(L, -2, "placement");
    lua_pushcfunction(L, addFocusPolicy, "focusPolicy");
    lua_setfield(L, -2, "focusPolicy");
    lua_pushcfunction(L, dispatchAction, "dispatch");
    lua_setfield(L, -2, "dispatch");
    lua_pushcfunction(L, writeConfigLog, "log");
    lua_setfield(L, -2, "log");
    lua_createtable(L, 0, 2);
    lua_pushcfunction(L, bindKey, "set");
    lua_setfield(L, -2, "set");
    lua_pushcfunction(L, declareMode, "mode");
    lua_setfield(L, -2, "mode");
    lua_setreadonly(L, -1, true);
    lua_setfield(L, -2, "keymap");
    lua_createtable(L, 0, 3);
    lua_pushcfunction(L, storeGet, "get");
    lua_setfield(L, -2, "get");
    lua_pushcfunction(L, storeSet, "set");
    lua_setfield(L, -2, "set");
    lua_pushcfunction(L, storeClear, "clear");
    lua_setfield(L, -2, "clear");
    lua_setreadonly(L, -1, true);
    lua_setfield(L, -2, "store");
    lua_setreadonly(L, -1, true);
    lua_setglobal(L, "omniwm");
}

omni_status resumeConfig(ConfigVM &vm, int arguments, uint64_t budget, char *error, size_t capacity) {
    lua_State *L = vm.thread;
    omni_status status;
    {
        CallScope scope(&vm, budget);
        vm.recordEntry();
        int result = lua_resume(L, nullptr, arguments);
        status = finishModuleCall(vm, L, result, error, capacity);
    }
    return enforceBudget(&vm, status, error, capacity);
}

void pushRect(lua_State *L, const omni_config_rect &rect) {
    lua_createtable(L, 0, 4);
    lua_pushnumber(L, rect.x);
    lua_rawsetfield(L, -2, "x");
    lua_pushnumber(L, rect.y);
    lua_rawsetfield(L, -2, "y");
    lua_pushnumber(L, rect.width);
    lua_rawsetfield(L, -2, "width");
    lua_pushnumber(L, rect.height);
    lua_rawsetfield(L, -2, "height");
    lua_setreadonly(L, -1, true);
}

void setRect(lua_State *L, const char *key, const omni_config_rect &rect) {
    if (!rect.present) return;
    pushRect(L, rect);
    lua_rawsetfield(L, -2, key);
}

struct InvalidSnapshot {};

std::string_view takeBytes(std::string_view &input, size_t length) {
    if (length > input.size()) {
        throw InvalidSnapshot{};
    }
    auto result = input.substr(0, length);
    input.remove_prefix(length);
    return result;
}

template<typename T> T readUnsigned(std::string_view &input) {
    const auto bytes = takeBytes(input, sizeof(T));
    T value = 0;
    for (size_t i = 0; i < sizeof(T); ++i) {
        value |= static_cast<T>(static_cast<uint8_t>(bytes[i])) << (8 * i);
    }
    return value;
}

void readStringField(lua_State *L, std::string_view &rows, const char *name) {
    const auto length = readUnsigned<uint32_t>(rows);
    if (length != UINT32_MAX) {
        const auto text = takeBytes(rows, length);
        lua_pushlstring(L, text.data(), text.size());
        lua_rawsetfield(L, -2, name);
    }
}

double readDouble(std::string_view &rows) {
    const auto bits = readUnsigned<uint64_t>(rows);
    double value;
    std::memcpy(&value, &bits, sizeof value);
    return value;
}

constexpr size_t rectBytes = sizeof(double[4]);

omni_config_rect readRect(std::string_view &rows) {
    omni_config_rect rect{};
    rect.x = readDouble(rows);
    rect.y = readDouble(rows);
    rect.width = readDouble(rows);
    rect.height = readDouble(rows);
    rect.present = true;
    return rect;
}

void readRectField(lua_State *L, std::string_view &rows, const char *name, bool pushes) {
    if (!pushes) {
        takeBytes(rows, rectBytes);
        return;
    }
    setRect(L, name, readRect(rows));
}

struct RowLayout {
    bool framed;
    bool pushesFrames;
    bool columned;
    bool pushesColumns;
    bool detailed;
    bool pushesDetails;
    bool pushesTopmost;
};

void pushNumberField(lua_State *L, const char *name, double value) {
    lua_pushnumber(L, value);
    lua_rawsetfield(L, -2, name);
}

void pushDetailFlag(lua_State *L, const char *name, bool value) {
    lua_pushboolean(L, value);
    lua_rawsetfield(L, -2, name);
}

void pushWindowDetails(lua_State *L, std::string_view &row, uint8_t flags) {
    const auto bits = readUnsigned<uint32_t>(row);
    int32_t pid;
    std::memcpy(&pid, &bits, sizeof(pid));
    pushNumberField(L, "pid", pid);
    pushNumberField(L, "windowNumber", readUnsigned<uint32_t>(row));
    readStringField(L, row, "app");
    lua_pushstring(L, flags & OMNI_CONFIG_WINDOW_FLOATING ? "floating" : "tiling");
    lua_rawsetfield(L, -2, "mode");
    const auto detailFlags = readUnsigned<uint8_t>(row);
    lua_pushstring(L, detailFlags & OMNI_CONFIG_DETAIL_NATIVE_FULLSCREEN ? "native-fullscreen" : "standard");
    lua_rawsetfield(L, -2, "layoutReason");
    if (detailFlags & (OMNI_CONFIG_DETAIL_FORCE_TILE | OMNI_CONFIG_DETAIL_FORCE_FLOAT)) {
        lua_pushstring(L, detailFlags & OMNI_CONFIG_DETAIL_FORCE_TILE ? "force-tile" : "force-float");
        lua_rawsetfield(L, -2, "manualOverride");
    }
    const char *hidden = nullptr;
    switch (detailFlags >> OMNI_CONFIG_DETAIL_HIDDEN_SHIFT) {
        case 0: break;
        case OMNI_CONFIG_DETAIL_WORKSPACE_INACTIVE: hidden = "workspace-inactive"; break;
        case OMNI_CONFIG_DETAIL_TAB_INACTIVE: hidden = "tab-inactive"; break;
        case OMNI_CONFIG_DETAIL_LAYOUT_TRANSIENT: hidden = "layout-transient"; break;
        case OMNI_CONFIG_DETAIL_SCRATCHPAD: hidden = "scratchpad"; break;
        default: throw InvalidSnapshot{};
    }
    if (hidden) {
        lua_pushstring(L, hidden);
        lua_rawsetfield(L, -2, "hiddenReason");
    }
    pushDetailFlag(L, "visible", detailFlags & OMNI_CONFIG_DETAIL_VISIBLE);
    pushDetailFlag(L, "appHidden", detailFlags & OMNI_CONFIG_DETAIL_APP_HIDDEN);
    const auto slot = readUnsigned<uint32_t>(row);
    pushDetailFlag(L, "scratchpad", slot != UINT32_MAX);
    if (slot != UINT32_MAX) {
        pushNumberField(L, "scratchpadSlot", slot);
    }
    const auto rank = readUnsigned<uint32_t>(row);
    if (rank != UINT32_MAX) {
        pushNumberField(L, "focusRank", rank);
    }
    const auto position = readUnsigned<uint32_t>(row);
    if (position != 0) {
        pushNumberField(L, "columnPosition", position);
        pushNumberField(L, "columnSize", readUnsigned<uint32_t>(row));
        pushNumberField(L, "columnSpan", readDouble(row));
    }
}

constexpr std::array columnViewports{"before", "intersecting", "after"};
static_assert(OMNI_CONFIG_COLUMN_VIEWPORT_AFTER + 1 == columnViewports.size());
constexpr uint8_t workspaceDetailFlags = OMNI_CONFIG_WORKSPACE_DETAIL_FOCUSED | OMNI_CONFIG_WORKSPACE_DETAIL_VISIBLE |
    OMNI_CONFIG_WORKSPACE_DETAIL_CURRENT | OMNI_CONFIG_WORKSPACE_DETAIL_DWINDLE | OMNI_CONFIG_WORKSPACE_DETAIL_COLUMNS;
constexpr uint8_t monitorDetailFlags = OMNI_CONFIG_MONITOR_DETAIL_MAIN | OMNI_CONFIG_MONITOR_DETAIL_CURRENT |
    OMNI_CONFIG_MONITOR_DETAIL_HAS_NOTCH | OMNI_CONFIG_MONITOR_DETAIL_NOTCH | OMNI_CONFIG_MONITOR_DETAIL_VERTICAL |
    OMNI_CONFIG_MONITOR_DETAIL_FULLSCREEN_OUTER_GAPS;

void pushWorkspaceColumns(lua_State *L, std::string_view &row) {
    const auto count = readUnsigned<uint16_t>(row);
    lua_createtable(L, count, 0);
    for (int column = 1; column <= count; ++column) {
        const auto bits = readUnsigned<uint8_t>(row);
        const auto viewport = bits >> OMNI_CONFIG_COLUMN_VIEWPORT_SHIFT;
        if (viewport >= columnViewports.size()) {
            throw InvalidSnapshot{};
        }
        lua_createtable(L, 0, 2);
        lua_pushstring(L, bits & OMNI_CONFIG_COLUMN_TABBED ? "tabbed" : "normal");
        lua_rawsetfield(L, -2, "mode");
        lua_pushstring(L, columnViewports[viewport]);
        lua_rawsetfield(L, -2, "viewport");
        lua_setreadonly(L, -1, true);
        lua_rawseti(L, -2, column);
    }
    lua_setreadonly(L, -1, true);
    lua_rawsetfield(L, -2, "columns");
}

void pushWorkspaceDetails(lua_State *L, std::string_view &row) {
    readStringField(L, row, "displayName");
    const auto number = readUnsigned<uint64_t>(row);
    if (number > OMNI_CONFIG_MAX_SAFE_INTEGER) {
        throw InvalidSnapshot{};
    }
    if (number != 0) {
        pushNumberField(L, "number", static_cast<double>(number));
    }
    const auto flags = readUnsigned<uint8_t>(row);
    const bool dwindle = flags & OMNI_CONFIG_WORKSPACE_DETAIL_DWINDLE;
    const bool columns = flags & OMNI_CONFIG_WORKSPACE_DETAIL_COLUMNS;
    if ((flags & ~workspaceDetailFlags) || (dwindle && columns)) {
        throw InvalidSnapshot{};
    }
    lua_pushstring(L, dwindle ? "dwindle" : "niri");
    lua_rawsetfield(L, -2, "layout");
    pushDetailFlag(L, "focused", flags & OMNI_CONFIG_WORKSPACE_DETAIL_FOCUSED);
    pushDetailFlag(L, "visible", flags & OMNI_CONFIG_WORKSPACE_DETAIL_VISIBLE);
    pushDetailFlag(L, "current", flags & OMNI_CONFIG_WORKSPACE_DETAIL_CURRENT);
    lua_createtable(L, 0, 4);
    for (const char *name : {"total", "tiled", "floating", "scratchpad"}) {
        pushNumberField(L, name, readUnsigned<uint32_t>(row));
    }
    lua_setreadonly(L, -1, true);
    lua_rawsetfield(L, -2, "windowCounts");
    readStringField(L, row, "focusedWindow");
    if (dwindle) {
        return;
    }
    pushNumberField(L, "scrollOffset", readDouble(row));
    if (columns) {
        pushWorkspaceColumns(L, row);
    }
}

void pushEdges(lua_State *L, std::string_view &row, const char *name) {
    lua_createtable(L, 0, 4);
    for (const char *edge : {"left", "right", "top", "bottom"}) {
        pushNumberField(L, edge, readDouble(row));
    }
    lua_setreadonly(L, -1, true);
    lua_rawsetfield(L, -2, name);
}

void pushMonitorDetails(lua_State *L, std::string_view &row) {
    const auto flags = readUnsigned<uint8_t>(row);
    if (flags & ~monitorDetailFlags) {
        throw InvalidSnapshot{};
    }
    pushDetailFlag(L, "main", flags & OMNI_CONFIG_MONITOR_DETAIL_MAIN);
    pushDetailFlag(L, "current", flags & OMNI_CONFIG_MONITOR_DETAIL_CURRENT);
    pushDetailFlag(L, "hasNotch", flags & OMNI_CONFIG_MONITOR_DETAIL_HAS_NOTCH);
    lua_pushstring(L, flags & OMNI_CONFIG_MONITOR_DETAIL_VERTICAL ? "vertical" : "horizontal");
    lua_rawsetfield(L, -2, "orientation");
    pushDetailFlag(L, "fullscreenUsesOuterGaps", flags & OMNI_CONFIG_MONITOR_DETAIL_FULLSCREEN_OUTER_GAPS);
    readStringField(L, row, "uuid");
    if (flags & OMNI_CONFIG_MONITOR_DETAIL_NOTCH) {
        lua_createtable(L, 0, 2);
        pushNumberField(L, "left", readDouble(row));
        pushNumberField(L, "right", readDouble(row));
        lua_setreadonly(L, -1, true);
        lua_rawsetfield(L, -2, "notch");
    }
    pushNumberField(L, "innerGap", readDouble(row));
    pushEdges(L, row, "outerGaps");
    pushNumberField(L, "menuBarHeight", readDouble(row));
    pushEdges(L, row, "reservedInsets");
    const auto bars = readUnsigned<uint8_t>(row);
    if (bars > OMNI_CONFIG_MONITOR_BAR_FRAME_LIMIT) {
        throw InvalidSnapshot{};
    }
    lua_createtable(L, bars, 0);
    for (int bar = 1; bar <= bars; ++bar) {
        pushRect(L, readRect(row));
        lua_rawseti(L, -2, bar);
    }
    lua_setreadonly(L, -1, true);
    lua_rawsetfield(L, -2, "barFrames");
}

template<typename Push> void pushRowDetails(std::string_view &rows, RowLayout layout, Push push) {
    if (!layout.detailed) {
        return;
    }
    const auto length = readUnsigned<uint16_t>(rows);
    auto detail = takeBytes(rows, length);
    if (layout.pushesDetails && !detail.empty()) {
        push(detail);
        if (!detail.empty()) {
            throw InvalidSnapshot{};
        }
    }
}

constexpr int windowDetailFields = 15;
constexpr int workspaceDetailFields = 10;
constexpr int monitorDetailFields = 12;

void pushLookupRow(lua_State *L, std::string_view &rows, uint8_t kind, RowLayout layout) {
    const bool window = kind == OMNI_CONFIG_READ_WORKSPACE_WINDOWS || kind == OMNI_CONFIG_READ_WINDOWS;
    const bool workspace = kind == OMNI_CONFIG_READ_WORKSPACES;
    const int fields = window ? 8 + (layout.pushesFrames && layout.pushesColumns)
        : workspace ? 3 : 2 + 3 * layout.pushesFrames;
    const int details = window ? windowDetailFields : workspace ? workspaceDetailFields : monitorDetailFields;
    lua_createtable(L, 0, fields + (layout.pushesDetails ? details : 0));
    readStringField(L, rows, "id");
    if (window) {
        readStringField(L, rows, "bundleId");
        readStringField(L, rows, "title");
        readStringField(L, rows, "workspace");
        readStringField(L, rows, "monitor");
        const auto flags = readUnsigned<uint8_t>(rows);
        lua_pushboolean(L, flags & OMNI_CONFIG_WINDOW_FLOATING);
        lua_rawsetfield(L, -2, "floating");
        if (flags & OMNI_CONFIG_WINDOW_FULLSCREEN) {
            lua_pushstring(L, flags & OMNI_CONFIG_WINDOW_NATIVE_FULLSCREEN ? "native" : "omniwm");
            lua_rawsetfield(L, -2, "fullscreen");
        }
        if (layout.pushesTopmost && (flags & OMNI_CONFIG_WINDOW_TOPMOST)) {
            pushDetailFlag(L, "topmost", true);
        }
        lua_pushboolean(L, flags & OMNI_CONFIG_WINDOW_MINIMIZED);
        lua_rawsetfield(L, -2, "minimized");
        if (layout.columned) {
            const auto column = readUnsigned<uint16_t>(rows);
            if (layout.pushesColumns && column != 0) {
                lua_pushnumber(L, column);
                lua_rawsetfield(L, -2, "column");
            }
        }
        if (layout.framed && readUnsigned<uint8_t>(rows) == OMNI_CONFIG_FRAME_PRESENT) {
            readRectField(L, rows, "frame", layout.pushesFrames);
        }
        pushRowDetails(rows, layout, [&](std::string_view &detail) { pushWindowDetails(L, detail, flags); });
    } else {
        readStringField(L, rows, "name");
        if (workspace) {
            readStringField(L, rows, "monitor");
            pushRowDetails(rows, layout, [&](std::string_view &detail) { pushWorkspaceDetails(L, detail); });
        } else {
            if (layout.framed) {
                readRectField(L, rows, "frame", layout.pushesFrames);
                readRectField(L, rows, "visibleFrame", layout.pushesFrames);
                readRectField(L, rows, "workingFrame", layout.pushesFrames);
            }
            pushRowDetails(rows, layout, [&](std::string_view &detail) { pushMonitorDetails(L, detail); });
        }
    }
    lua_setreadonly(L, -1, true);
}

void pushPlacement(lua_State *L, std::string_view &rows) {
    lua_createtable(L, 0, 6);
    readStringField(L, rows, "workspace");
    readStringField(L, rows, "display");
    const auto flags = readUnsigned<uint8_t>(rows);
    if (flags & OMNI_CONFIG_PLACEMENT_COLUMN) {
        lua_pushnumber(L, readUnsigned<uint16_t>(rows));
        lua_rawsetfield(L, -2, "column");
        lua_pushnumber(L, readUnsigned<uint16_t>(rows));
        lua_rawsetfield(L, -2, "columns");
        const auto members = readUnsigned<uint16_t>(rows);
        lua_createtable(L, members, 0);
        for (int member = 1; member <= members; ++member) {
            const auto id = takeBytes(rows, readUnsigned<uint32_t>(rows));
            lua_pushlstring(L, id.data(), id.size());
            lua_rawseti(L, -2, member);
        }
        lua_setreadonly(L, -1, true);
        lua_rawsetfield(L, -2, "members");
        lua_pushboolean(L, flags & OMNI_CONFIG_PLACEMENT_VERTICAL);
        lua_rawsetfield(L, -2, "vertical");
    }
    lua_setreadonly(L, -1, true);
}

void pushFocusTarget(lua_State *L, std::string_view &rows) {
    lua_createtable(L, 0, 2);
    readStringField(L, rows, "id");
    lua_pushboolean(L, readUnsigned<uint8_t>(rows) & OMNI_CONFIG_FOCUS_TARGET_NATIVE_FULLSCREEN);
    lua_rawsetfield(L, -2, "nativeFullscreen");
    lua_setreadonly(L, -1, true);
}

void pushDwindleNode(lua_State *L, std::string_view &rows) {
    const auto tag = readUnsigned<uint8_t>(rows);
    lua_createtable(L, 0, 3);
    if (tag == OMNI_CONFIG_DWINDLE_SPLIT) {
        lua_pushstring(L, "split");
        lua_rawsetfield(L, -2, "kind");
        const auto orientation = readUnsigned<uint8_t>(rows);
        if (orientation > OMNI_CONFIG_DWINDLE_VERTICAL) {
            throw InvalidSnapshot{};
        }
        lua_pushstring(L, orientation == OMNI_CONFIG_DWINDLE_VERTICAL ? "vertical" : "horizontal");
        lua_rawsetfield(L, -2, "orientation");
        lua_pushnumber(L, readDouble(rows));
        lua_rawsetfield(L, -2, "ratio");
    } else if (tag == OMNI_CONFIG_DWINDLE_LEAF) {
        lua_pushstring(L, "leaf");
        lua_rawsetfield(L, -2, "kind");
        const auto active = readUnsigned<uint16_t>(rows);
        const auto members = readUnsigned<uint16_t>(rows);
        if (active == 0 || active > members) {
            throw InvalidSnapshot{};
        }
        lua_createtable(L, members, 0);
        for (int member = 1; member <= members; ++member) {
            const auto id = takeBytes(rows, readUnsigned<uint32_t>(rows));
            lua_pushlstring(L, id.data(), id.size());
            lua_rawseti(L, -2, member);
        }
        lua_setreadonly(L, -1, true);
        lua_rawsetfield(L, -2, "members");
        lua_pushnumber(L, active);
        lua_rawsetfield(L, -2, "active");
    } else {
        throw InvalidSnapshot{};
    }
    lua_setreadonly(L, -1, true);
}

void pushDwindle(lua_State *L, std::string_view &rows) {
    lua_createtable(L, 0, 4);
    readStringField(L, rows, "workspaceId");
    const auto count = readUnsigned<uint16_t>(rows);
    lua_createtable(L, count, 0);
    for (int node = 1; node <= count; ++node) {
        pushDwindleNode(L, rows);
        lua_rawseti(L, -2, node);
    }
    lua_setreadonly(L, -1, true);
    lua_rawsetfield(L, -2, "nodes");
    const auto preselect = readUnsigned<uint8_t>(rows);
    if (preselect > dwindleDirections.size()) {
        throw InvalidSnapshot{};
    }
    if (preselect != 0) {
        lua_pushstring(L, dwindleDirections[preselect - 1]);
        lua_rawsetfield(L, -2, "preselect");
    }
    readStringField(L, rows, "revision");
    lua_setreadonly(L, -1, true);
}

void pushMarkRow(lua_State *L, std::string_view &row) {
    constexpr std::array fields{"name", "id", "workspaceId", "workspace", "appName", "bundleId", "title"};
    lua_createtable(L, 0, fields.size());
    for (const auto *field : fields) {
        readStringField(L, row, field);
    }
}

void pushAppRow(lua_State *L, std::string_view &row) {
    lua_createtable(L, 0, 4);
    readStringField(L, row, "bundleId");
    readStringField(L, row, "name");
    const auto hasSize = readUnsigned<uint8_t>(row);
    if (hasSize > 1) {
        throw InvalidSnapshot{};
    }
    if (hasSize) {
        pushNumberField(L, "windowWidth", readDouble(row));
        pushNumberField(L, "windowHeight", readDouble(row));
    }
}

void readRuleStringList(lua_State *L, std::string_view &row, const char *field, uint8_t count) {
    lua_createtable(L, count, 0);
    for (int index = 1; index <= count; ++index) {
        const auto item = takeBytes(row, readUnsigned<uint32_t>(row));
        lua_pushlstring(L, item.data(), item.size());
        lua_rawseti(L, -2, index);
    }
    lua_setreadonly(L, -1, true);
    lua_rawsetfield(L, -2, field);
}

void pushRuleRow(lua_State *L, std::string_view &row) {
    constexpr std::array strings{
        "bundleId", "appNameSubstring", "titleSubstring", "titleRegex", "axRole", "axSubrole", "layout", "assignToWorkspace",
        "borderPlacement"
    };
    constexpr std::array numbers{
        std::pair{OMNI_CONFIG_RULE_INITIAL_SPAN, "initialContainerPrimarySpan"},
        std::pair{OMNI_CONFIG_RULE_MIN_WIDTH, "minWidth"},
        std::pair{OMNI_CONFIG_RULE_MIN_HEIGHT, "minHeight"},
        std::pair{OMNI_CONFIG_RULE_SCRATCHPAD, "scratchpad"}
    };
    lua_createtable(L, 0, 21);
    readStringField(L, row, "id");
    pushNumberField(L, "position", readUnsigned<uint16_t>(row));
    for (const auto *field : strings) {
        readStringField(L, row, field);
    }
    const auto flags = readUnsigned<uint8_t>(row);
    const auto exemption = readUnsigned<uint8_t>(row);
    if ((flags & OMNI_CONFIG_RULE_ASSIGN_ALL) && !(flags & OMNI_CONFIG_RULE_ASSIGN_ALL_PRESENT)) {
        throw InvalidSnapshot{};
    }
    if ((exemption & ~(OMNI_CONFIG_RULE_EXEMPT_PRESENT | OMNI_CONFIG_RULE_EXEMPT)) ||
        ((exemption & OMNI_CONFIG_RULE_EXEMPT) && !(exemption & OMNI_CONFIG_RULE_EXEMPT_PRESENT))) {
        throw InvalidSnapshot{};
    }
    if (flags & OMNI_CONFIG_RULE_ASSIGN_ALL_PRESENT) {
        pushDetailFlag(L, "assignToWorkspaceForAllWindows", flags & OMNI_CONFIG_RULE_ASSIGN_ALL);
    }
    if (exemption & OMNI_CONFIG_RULE_EXEMPT_PRESENT) {
        pushDetailFlag(L, "exemptFromInactiveDimming", exemption & OMNI_CONFIG_RULE_EXEMPT);
    }
    for (const auto &[bit, name] : numbers) {
        if (flags & bit) {
            pushNumberField(L, name, readDouble(row));
        }
    }
    pushNumberField(L, "specificity", readUnsigned<uint8_t>(row));
    pushDetailFlag(L, "isValid", flags & OMNI_CONFIG_RULE_VALID);
    readStringField(L, row, "invalidRegexMessage");
    readRuleStringList(L, row, "validationMessages", readUnsigned<uint8_t>(row));
    if (flags & OMNI_CONFIG_RULE_PASS_THROUGH) {
        const auto count = readUnsigned<uint8_t>(row);
        if (count > OMNI_CONFIG_RULE_PASS_THROUGH_LIMIT) {
            throw InvalidSnapshot{};
        }
        readRuleStringList(L, row, "passThrough", count);
    }
}

void sealSlot(lua_State *L, int slot) {
    if (!lua_isnil(L, slot)) {
        lua_setreadonly(L, slot, true);
    }
}

void pushBarFlag(
    lua_State *L, std::string_view &row, uint32_t allowed, std::initializer_list<std::pair<uint32_t, const char *>> fields
) {
    const auto flags = readUnsigned<uint8_t>(row);
    if (flags & ~allowed) {
        throw InvalidSnapshot{};
    }
    for (const auto &[bit, name] : fields) {
        pushDetailFlag(L, name, flags & bit);
    }
}

void pushBarPill(lua_State *L, std::string_view &row) {
    lua_createtable(L, 0, 6);
    readStringField(L, row, "id");
    readStringField(L, row, "bundleId");
    readStringField(L, row, "name");
    pushBarFlag(L, row, OMNI_CONFIG_BAR_FOCUSED, {{OMNI_CONFIG_BAR_FOCUSED, "focused"}});
    const auto count = readUnsigned<uint16_t>(row);
    if (count == 0) {
        throw InvalidSnapshot{};
    }
    pushNumberField(L, "windowCount", count);
    lua_createtable(L, count, 0);
    for (int window = 1; window <= count; ++window) {
        lua_createtable(L, 0, 3);
        readStringField(L, row, "id");
        readStringField(L, row, "title");
        pushBarFlag(L, row, OMNI_CONFIG_BAR_FOCUSED, {{OMNI_CONFIG_BAR_FOCUSED, "focused"}});
        lua_setreadonly(L, -1, true);
        lua_rawseti(L, -2, window);
    }
    lua_setreadonly(L, -1, true);
    lua_rawsetfield(L, -2, "windows");
    lua_setreadonly(L, -1, true);
}

void pushBarDisplay(lua_State *L, std::string_view &row) {
    lua_createtable(L, 0, 9);
    readStringField(L, row, "id");
    readStringField(L, row, "name");
    constexpr uint32_t allowed = OMNI_CONFIG_BAR_ENABLED | OMNI_CONFIG_BAR_VISIBLE | OMNI_CONFIG_BAR_LABELS;
    pushBarFlag(L, row, allowed, {
        {OMNI_CONFIG_BAR_ENABLED, "enabled"}, {OMNI_CONFIG_BAR_VISIBLE, "visible"},
        {OMNI_CONFIG_BAR_LABELS, "showLabels"}
    });
    pushNumberField(L, "backgroundOpacity", readDouble(row));
    pushNumberField(L, "barHeight", readDouble(row));
}

void pushBarContainer(lua_State *L, std::string_view &row, uint8_t kind) {
    lua_createtable(L, 0, 6);
    if (kind == OMNI_CONFIG_BAR_ROW_WORKSPACE) {
        readStringField(L, row, "id");
        readStringField(L, row, "rawName");
        readStringField(L, row, "displayName");
        if (const auto number = readUnsigned<uint64_t>(row)) {
            if (number > OMNI_CONFIG_MAX_SAFE_INTEGER) {
                throw InvalidSnapshot{};
            }
            pushNumberField(L, "number", static_cast<double>(number));
        }
        pushBarFlag(L, row, OMNI_CONFIG_BAR_FOCUSED, {{OMNI_CONFIG_BAR_FOCUSED, "focused"}});
    } else {
        pushNumberField(L, "index", readUnsigned<uint16_t>(row));
        readStringField(L, row, "label");
        pushBarFlag(L, row, OMNI_CONFIG_BAR_VISIBLE, {{OMNI_CONFIG_BAR_VISIBLE, "visible"}});
    }
}

void pushWorkspaceBar(lua_State *L, std::string_view &rows, uint16_t count) {
    if (count == 0) {
        lua_pushnil(L);
        return;
    }
    if (readUnsigned<uint8_t>(rows) != OMNI_CONFIG_BAR_ROW_HEADER) {
        throw InvalidSnapshot{};
    }
    lua_createtable(L, 0, 2);
    const int result = lua_gettop(L);
    readStringField(L, rows, "interactionDisplay");
    lua_createtable(L, 0, 0);
    lua_pushvalue(L, -1);
    lua_rawsetfield(L, result, "displays");
    const int displays = lua_gettop(L);
    const int display = displays + 1;
    const int workspaces = displays + 2;
    const int scratchpads = displays + 3;
    const int container = displays + 4;
    const int pills = displays + 5;
    for (int slot = display; slot <= pills; ++slot) {
        lua_pushnil(L);
    }
    int displayCount = 0;
    int workspaceCount = 0;
    int scratchpadCount = 0;
    int pillCount = 0;
    const auto closeContainer = [&] {
        sealSlot(L, pills);
        sealSlot(L, container);
        lua_pushnil(L);
        lua_replace(L, pills);
        lua_pushnil(L);
        lua_replace(L, container);
    };
    const auto openArray = [&](const char *name, int slot) {
        lua_createtable(L, 0, 0);
        lua_pushvalue(L, -1);
        lua_rawsetfield(L, -3, name);
        lua_replace(L, slot);
    };
    for (uint16_t index = 1; index < count; ++index) {
        const auto kind = readUnsigned<uint8_t>(rows);
        switch (kind) {
        case OMNI_CONFIG_BAR_ROW_DISPLAY:
            closeContainer();
            sealSlot(L, workspaces);
            sealSlot(L, scratchpads);
            sealSlot(L, display);
            pushBarDisplay(L, rows);
            openArray("scratchpads", scratchpads);
            openArray("workspaces", workspaces);
            lua_pushvalue(L, -1);
            lua_rawseti(L, displays, ++displayCount);
            lua_replace(L, display);
            workspaceCount = 0;
            scratchpadCount = 0;
            break;
        case OMNI_CONFIG_BAR_ROW_SCRATCHPAD:
        case OMNI_CONFIG_BAR_ROW_WORKSPACE: {
            if (lua_isnil(L, display)) {
                throw InvalidSnapshot{};
            }
            closeContainer();
            pushBarContainer(L, rows, kind);
            openArray("windows", pills);
            lua_pushvalue(L, -1);
            const bool workspace = kind == OMNI_CONFIG_BAR_ROW_WORKSPACE;
            lua_rawseti(L, workspace ? workspaces : scratchpads, workspace ? ++workspaceCount : ++scratchpadCount);
            lua_replace(L, container);
            pillCount = 0;
            break;
        }
        case OMNI_CONFIG_BAR_ROW_PILL:
            if (lua_isnil(L, pills)) {
                throw InvalidSnapshot{};
            }
            pushBarPill(L, rows);
            lua_rawseti(L, pills, ++pillCount);
            break;
        default:
            throw InvalidSnapshot{};
        }
    }
    closeContainer();
    sealSlot(L, workspaces);
    sealSlot(L, scratchpads);
    sealSlot(L, display);
    lua_settop(L, displays);
    lua_setreadonly(L, displays, true);
    lua_pop(L, 1);
    lua_setreadonly(L, result, true);
}

template <auto PushRow>
void pushWholeList(lua_State *L, std::string_view &rows, uint16_t count) {
    lua_createtable(L, count, 0);
    for (int row = 1; row <= count; ++row) {
        PushRow(L, rows);
        lua_setreadonly(L, -1, true);
        lua_rawseti(L, -2, row);
    }
    lua_setreadonly(L, -1, true);
}

void pushShellStrings(lua_State *L, std::string_view &rows, int count) {
    lua_createtable(L, count, 0);
    for (int index = 1; index <= count; ++index) {
        const auto text = takeBytes(rows, readUnsigned<uint32_t>(rows));
        lua_pushlstring(L, text.data(), text.size());
        lua_rawseti(L, -2, index);
    }
    lua_setreadonly(L, -1, true);
}

void pushShellWidget(lua_State *L, std::string_view &rows) {
    lua_createtable(L, 0, 5);
    readStringField(L, rows, "name");
    constexpr std::array states{"loading", "loaded", "failed", "fallback"};
    static_assert(OMNI_CONFIG_SHELL_STATE_LOADING == 0 && OMNI_CONFIG_SHELL_STATE_LOADED == 1 &&
        OMNI_CONFIG_SHELL_STATE_FAILED == 2 && OMNI_CONFIG_SHELL_STATE_FALLBACK == states.size() - 1);
    const auto state = readUnsigned<uint8_t>(rows);
    if (state >= states.size()) {
        throw InvalidSnapshot{};
    }
    lua_pushstring(L, states[state]);
    lua_rawsetfield(L, -2, "state");
    readStringField(L, rows, "source");
    readStringField(L, rows, "error");
    pushShellStrings(L, rows, readUnsigned<uint16_t>(rows));
    lua_rawsetfield(L, -2, "placements");
}

void pushShellReport(lua_State *L, std::string_view &rows, uint16_t count) {
    if (count == 0) {
        lua_pushnil(L);
        return;
    }
    const auto widgetCount = readUnsigned<uint16_t>(rows);
    if (widgetCount >= count) {
        throw InvalidSnapshot{};
    }
    lua_createtable(L, 0, 3);
    readStringField(L, rows, "profile");
    pushWholeList<pushShellWidget>(L, rows, widgetCount);
    lua_rawsetfield(L, -2, "widgets");
    pushShellStrings(L, rows, count - 1 - widgetCount);
    lua_rawsetfield(L, -2, "problems");
    lua_setreadonly(L, -1, true);
}

void pushInactiveDimming(lua_State *L, std::string_view &rows, uint16_t count) {
    if (count == 0) {
        lua_pushnil(L);
        return;
    }
    const auto flags = readUnsigned<uint8_t>(rows);
    if (count != 1 || (flags & ~(OMNI_CONFIG_DIMMING_ENABLED | OMNI_CONFIG_DIMMING_LIGHT))) {
        throw InvalidSnapshot{};
    }
    lua_createtable(L, 0, 3);
    pushDetailFlag(L, "enabled", flags & OMNI_CONFIG_DIMMING_ENABLED);
    lua_pushstring(L, flags & OMNI_CONFIG_DIMMING_LIGHT ? "light" : "dark");
    lua_rawsetfield(L, -2, "direction");
    pushNumberField(L, "strength", readDouble(rows));
    lua_setreadonly(L, -1, true);
}

struct WholeList {
    uint32_t bit;
    std::string_view name;
    void (*push)(lua_State *, std::string_view &, uint16_t);
};

constexpr std::array wholeLists{
    WholeList{OMNI_CONFIG_READ_MARKS, marksRead, pushWholeList<pushMarkRow>},
    WholeList{OMNI_CONFIG_READ_APPS, appsRead, pushWholeList<pushAppRow>},
    WholeList{OMNI_CONFIG_READ_RULES, rulesRead, pushWholeList<pushRuleRow>},
    WholeList{OMNI_CONFIG_READ_WORKSPACE_BAR, workspaceBarRead, pushWorkspaceBar},
    WholeList{OMNI_CONFIG_READ_SHELL, shellRead, pushShellReport},
    WholeList{OMNI_CONFIG_READ_INACTIVE_DIMMING, inactiveDimmingRead, pushInactiveDimming}
};
static_assert(OMNI_CONFIG_SECTION_APPS == OMNI_CONFIG_SECTION_MARKS + 1 &&
    OMNI_CONFIG_SECTION_RULES == OMNI_CONFIG_SECTION_MARKS + 2 &&
    OMNI_CONFIG_SECTION_WORKSPACE_BAR == OMNI_CONFIG_SECTION_MARKS + 3 &&
    OMNI_CONFIG_SECTION_SHELL == OMNI_CONFIG_SECTION_MARKS + 4 &&
    OMNI_CONFIG_SECTION_INACTIVE_DIMMING == OMNI_CONFIG_SECTION_MARKS + 5);

void pushLookups(lua_State *L, omni_config_span snapshot, uint32_t reads) {
    if (!snapshot.data) {
        throw InvalidSnapshot{};
    }
    const int context = lua_gettop(L);
    const auto fieldCount = __builtin_popcount(reads & snapshotSections);
    const auto requestedDetails = reads & detailsMask;
    lua_createtable(L, 0, fieldCount + (requestedDetails != 0));
    if (requestedDetails) {
        lua_createtable(L, 0, __builtin_popcount(requestedDetails));
        lua_rawsetfield(L, -2, detailsRead.data());
    }
    std::string_view input(snapshot.data, snapshot.length);
    while (!input.empty()) {
        const auto kind = readUnsigned<uint8_t>(input);
        const auto flags = readUnsigned<uint8_t>(input);
        const auto count = readUnsigned<uint16_t>(input);
        const auto length = readUnsigned<uint32_t>(input);
        auto rows = takeBytes(input, length);
        if (kind == OMNI_CONFIG_SECTION_DWINDLE) {
            if (!(reads & OMNI_CONFIG_READ_DWINDLE)) {
                continue;
            }
            reads &= ~OMNI_CONFIG_READ_DWINDLE;
            if ((flags & ~OMNI_CONFIG_SECTION_TRUNCATED) || count > 1) {
                throw InvalidSnapshot{};
            }
            lua_pushboolean(L, flags & OMNI_CONFIG_SECTION_TRUNCATED);
            lua_rawsetfield(L, -2, dwindleRead.data());
            if (count == 1) {
                pushDwindle(L, rows);
                lua_rawsetfield(L, context, dwindleRead.data());
            }
            if (!rows.empty()) {
                throw InvalidSnapshot{};
            }
            continue;
        }
        if (kind >= OMNI_CONFIG_SECTION_MARKS && kind < OMNI_CONFIG_SECTION_MARKS + wholeLists.size()) {
            const auto &list = wholeLists[kind - OMNI_CONFIG_SECTION_MARKS];
            if (!(reads & list.bit)) {
                continue;
            }
            reads &= ~list.bit;
            if (flags & ~OMNI_CONFIG_SECTION_TRUNCATED) {
                throw InvalidSnapshot{};
            }
            lua_pushboolean(L, flags & OMNI_CONFIG_SECTION_TRUNCATED);
            lua_rawsetfield(L, -2, list.name.data());
            list.push(L, rows, count);
            lua_rawsetfield(L, context, list.name.data());
            if (!rows.empty()) {
                throw InvalidSnapshot{};
            }
            continue;
        }
        if (!(kind & reads)) {
            continue;
        }
        const auto bit = std::find(readBits.begin(), readBits.end(), kind);
        if (bit == readBits.end()) {
            throw InvalidSnapshot{};
        }
        reads &= ~kind;
        const RowLayout layout{
            .framed = (flags & OMNI_CONFIG_SECTION_FRAMES) != 0,
            .pushesFrames = (kind & framedLists) && (reads & (kind << OMNI_CONFIG_READ_FRAME_SHIFT)),
            .columned = (flags & OMNI_CONFIG_SECTION_COLUMNS) != 0,
            .pushesColumns = (kind & columnedLists) && (reads & (kind << OMNI_CONFIG_READ_COLUMN_SHIFT)),
            .detailed = (flags & OMNI_CONFIG_SECTION_DETAILS) != 0,
            .pushesDetails = (kind & detailedLists) && (requestedDetails & (kind << OMNI_CONFIG_READ_DETAIL_SHIFT)),
            .pushesTopmost = (reads & OMNI_CONFIG_READ_TOPMOST) != 0,
        };
        if ((layout.pushesFrames && !layout.framed) || (layout.pushesColumns && !layout.columned) ||
            (layout.columned && !(kind & columnedLists)) || (layout.pushesDetails && !layout.detailed) ||
            (layout.detailed && !(kind & detailedLists))) {
            throw InvalidSnapshot{};
        }
        const auto name = readNames[bit - readBits.begin()];
        lua_pushboolean(L, flags & OMNI_CONFIG_SECTION_TRUNCATED);
        lua_rawsetfield(L, -2, name);
        if (layout.pushesDetails) {
            lua_rawgetfield(L, -1, detailsRead.data());
            pushDetailFlag(L, name, flags & OMNI_CONFIG_SECTION_DETAILS_TRUNCATED);
            lua_pop(L, 1);
        }
        if (kind == OMNI_CONFIG_READ_PLACEMENT || kind == OMNI_CONFIG_READ_FOCUS_TARGET) {
            if (count > 1) {
                throw InvalidSnapshot{};
            }
            if (count == 1) {
                if (kind == OMNI_CONFIG_READ_PLACEMENT) {
                    pushPlacement(L, rows);
                } else {
                    pushFocusTarget(L, rows);
                }
                lua_rawsetfield(L, context, name);
            }
        } else {
            lua_createtable(L, count, 0);
            for (int row = 1; row <= count; ++row) {
                pushLookupRow(L, rows, kind, layout);
                lua_rawseti(L, -2, row);
            }
            lua_setreadonly(L, -1, true);
            lua_rawsetfield(L, context, name);
        }
        if (!rows.empty()) {
            throw InvalidSnapshot{};
        }
    }
    if (reads & snapshotSections) {
        throw InvalidSnapshot{};
    }
    if (requestedDetails) {
        lua_rawgetfield(L, -1, detailsRead.data());
        lua_setreadonly(L, -1, true);
        lua_pop(L, 1);
    }
    lua_setreadonly(L, -1, true);
    lua_rawsetfield(L, context, "truncated");
}

void pushContext(lua_State *L, const omni_config_trigger &trigger, bool event, uint32_t reads) {
    const auto *edge = trigger.edge;
    const char *flag = nullptr;
    int capacity = event ? (trigger.id.data != nullptr) + (trigger.name.data != nullptr)
        + (trigger.bundle_id.data != nullptr) : 4;
    if (edge) {
        switch (edge->kind) {
        case OMNI_WINDOW_MINIMIZED: flag = "minimized"; break;
        case OMNI_WINDOW_FULLSCREEN: flag = "fullscreen"; break;
        case OMNI_WINDOW_FLOATING: flag = "floating"; break;
        default: break;
        }
        capacity += 1 + (edge->id.data != nullptr) + (edge->name.data != nullptr)
            + (edge->previous_id.data != nullptr) + (edge->previous_name.data != nullptr)
            + edge->frame.present + edge->previous_frame.present + edge->visible_frame.present
            + edge->previous_visible_frame.present + (flag != nullptr);
    }
    lua_createtable(L, 0, capacity + (reads ? 1 + __builtin_popcount(reads & snapshotSections) : 0));
    auto field = [L](const char *name, omni_config_span value) {
        if (value.data) {
            lua_pushlstring(L, value.data, value.length);
            lua_rawsetfield(L, -2, name);
        }
    };
    field(event ? "id" : "windowId", trigger.id);
    field("bundleId", trigger.bundle_id);
    field(event ? "name" : "workspace", trigger.name);
    field("layout", trigger.layout);
    if (edge && edge->kind == OMNI_EDGE_APPEARANCE) {
        const char *theme = edge->flag ? "dark" : "light";
        lua_pushstring(L, theme);
        lua_rawsetfield(L, -2, "theme");
    } else if (edge) {
        lua_pushnumber(L, static_cast<double>(edge->missed));
        lua_rawsetfield(L, -2, "missed");
        if (edge->kind == OMNI_WINDOW_TITLE) {
            field("title", edge->name);
        } else if (flag) {
            lua_pushboolean(L, edge->flag);
            lua_rawsetfield(L, -2, flag);
        } else if (edge->kind == OMNI_EDGE_GEOMETRY) {
            setRect(L, "frame", edge->frame);
            setRect(L, "previousFrame", edge->previous_frame);
            setRect(L, "visibleFrame", edge->visible_frame);
            setRect(L, "previousVisibleFrame", edge->previous_visible_frame);
        } else if (edge->kind == OMNI_EDGE_WORKSPACE || edge->kind == OMNI_EDGE_MONITOR) {
            const bool workspace = edge->kind == OMNI_EDGE_WORKSPACE;
            field(workspace ? "workspaceId" : "monitorId", edge->id);
            field(workspace ? "workspaceName" : "monitorName", edge->name);
            field(workspace ? "previousWorkspaceId" : "previousMonitorId", edge->previous_id);
            field(workspace ? "previousWorkspaceName" : "previousMonitorName", edge->previous_name);
        }
    }
    if (reads) {
        pushLookups(L, trigger.snapshot, reads);
    }
    lua_setreadonly(L, -1, true);
}

void pushLaunchResult(lua_State *L, const omni_config_launch_result &result) {
    lua_createtable(L, 0, 5 + result.has_code + result.has_signal + (result.error.data != nullptr));
    auto field = [L](const char *name, omni_config_span value) {
        lua_pushlstring(L, value.data ? value.data : "", value.length);
        lua_rawsetfield(L, -2, name);
    };
    field("status", result.status);
    field("stdout", result.standard_output);
    field("stderr", result.standard_error);
    if (result.error.data) {
        field("error", result.error);
    }
    if (result.has_code) {
        lua_pushinteger(L, result.code);
        lua_rawsetfield(L, -2, "code");
    }
    if (result.has_signal) {
        lua_pushinteger(L, result.signal);
        lua_rawsetfield(L, -2, "signal");
    }
    lua_pushboolean(L, result.stdout_truncated);
    lua_rawsetfield(L, -2, "stdoutTruncated");
    lua_pushboolean(L, result.stderr_truncated);
    lua_rawsetfield(L, -2, "stderrTruncated");
    lua_setreadonly(L, -1, true);
}

}

struct omni_config_vm final : ConfigVM {
    using ConfigVM::ConfigVM;
};

omni_status omni_config_load(const char *chunk_name, omni_config_span source,
    size_t heap_limit, uint64_t cpu_budget_ns, const omni_config_callbacks *callbacks,
    void *context, omni_config_stats *stats, char *error, size_t error_capacity, omni_config_vm **resident) noexcept {
    using namespace omni_detail;
    if (resident) {
        *resident = nullptr;
    }
    if (stats != nullptr) {
        *stats = {};
    }
    if (error != nullptr && error_capacity > 0) {
        error[0] = '\0';
    }
    if (!chunk_name || (!source.data && source.length) || !callbacks || !callbacks->resolve || !callbacks->bind || !cpu_budget_ns) {
        copyMessage("invalid config evaluator arguments", error, error_capacity);
        return OMNI_ERR_INTERNAL;
    }
    if (source.length > OMNI_CONFIG_BYTE_LIMIT) {
        copyMessage("config source exceeds 1 MiB", error, error_capacity);
        return OMNI_ERR_COMPILE;
    }
    std::unique_ptr<omni_config_vm> owned;
    omni_status status = OMNI_ERR_MEMORY;
    try {
        owned = std::make_unique<omni_config_vm>(*callbacks, context);
        auto &vm = *owned;
        if (openRuntime(vm, heap_limit, static_cast<ModuleRuntime *>(&vm), trackConfigMetrics)) {
            liveVMs.fetch_add(1, std::memory_order_relaxed);
            installConfig(vm.main);
            sandboxRuntime(vm);
            vm.modules.push_back({chunk_name});
            vm.chain.push_back(0);
            status = loadChunk(vm.thread, chunk_name, source, vm.location.line, error, error_capacity);
            if (status == OMNI_OK) {
                status = resumeConfig(vm, 0, cpu_budget_ns, error, error_capacity);
            }
        } else {
            copyMessage("unable to allocate the config VM", error, error_capacity);
        }
    } catch (const std::bad_alloc &) {
        copyMessage("config allocation failed", error, error_capacity);
        status = OMNI_ERR_MEMORY;
    } catch (...) {
        if (!owned || owned->timer == nullptr) {
            copyMessage("unable to initialize the config VM within its heap limit", error, error_capacity);
        } else {
            copyMessage("unexpected config evaluator error", error, error_capacity);
            status = OMNI_ERR_INTERNAL;
        }
    }
    trimUTF8End(error, error_capacity);
    if (stats && owned) {
        if constexpr (trackConfigMetrics) {
            stats->peak_bytes = owned->peak;
            stats->allocations = owned->allocations;
        }
        stats->location = owned->location;
        stats->module_executions = owned->moduleExecutions;
    }
    if (status == OMNI_OK && resident) {
        owned->finishLoadedTimers();
        if (!owned->functions.empty() || owned->timerCallbacks.occupiedMask()) {
            lua_settop(owned->thread, 0);
            owned->context = nullptr;
            *resident = owned.release();
        }
    }
    return status;
}

const omni_config_timer *omni_config_timer_at(const omni_config_vm *vm, uint32_t position) noexcept {
    const auto *slot = vm ? vm->timerCallbacks.at(position) : nullptr;
    return slot && !(vm->cancelledTimers & (uint32_t{1} << position)) ? &slot->payload : nullptr;
}

double omni_config_timer_rearm(const omni_config_vm *vm, uint32_t position) noexcept {
    if (!vm || vm->invoking || position >= OMNI_CONFIG_TIMER_LIMIT || !(vm->rearmedTimers & (uint32_t{1} << position))) {
        return 0;
    }
    return vm->timerRearmSeconds[position];
}

void omni_config_finish_timers(omni_config_vm *vm, uint32_t mask, bool commit) noexcept {
    if (vm && !vm->invoking) {
        vm->finishTimers(mask, commit);
    }
}

void omni_config_release_timer(omni_config_vm *vm, uint32_t callback_id) noexcept {
    if (vm && !vm->invoking && vm->timerCallbacks.find(callback_id)) {
        vm->releaseTimer(TimerCallbacks::index(callback_id));
    }
}

bool omni_config_has_launches(const omni_config_vm *vm) noexcept {
    return vm && !vm->launchCallbacks.empty();
}

void omni_config_finish_launches(omni_config_vm *vm, bool commit) noexcept {
    if (vm && !vm->invoking) {
        vm->launchCallbacks.finish(vm->thread, commit);
    }
}

void omni_config_release_launch(omni_config_vm *vm, uint32_t callback_id) noexcept {
    if (vm && !vm->invoking) {
        vm->launchCallbacks.release(vm->thread, callback_id);
    }
}

void omni_config_clear_launches(omni_config_vm *vm) noexcept {
    if (vm && !vm->invoking) {
        vm->launchCallbacks.clear(vm->thread);
    }
}

omni_status omni_config_evaluate(const char *chunk_name, omni_config_span source,
    size_t heap_limit, uint64_t cpu_budget_ns, const omni_config_callbacks *callbacks,
    void *context, omni_config_stats *stats, char *error, size_t error_capacity) noexcept {
    return omni_config_load(chunk_name, source, heap_limit, cpu_budget_ns, callbacks, context, stats,
        error, error_capacity, nullptr);
}

static omni_status invokeConfig(omni_config_vm *vm, uint32_t callback_id, omni_config_trigger trigger,
    const omni_config_launch_result *launch_result, uint64_t cpu_budget_ns, void *context, omni_config_stats *stats,
    char *error, size_t error_capacity) noexcept {
    if (stats) {
        *stats = {};
    }
    if (error && error_capacity) {
        error[0] = '\0';
    }
    if (!vm || !cpu_budget_ns || vm->invoking || vm->pendingTimers || vm->launchCallbacks.pending()) {
        copyMessage("invalid config callback", error, error_capacity);
        return OMNI_ERR_INTERNAL;
    }
    Callback function;
    if (launch_result) {
        const auto *callback = vm->launchCallbacks.find(callback_id);
        if (!callback) {
            copyMessage("invalid launch result callback", error, error_capacity);
            return OMNI_ERR_INTERNAL;
        }
        function = *callback;
    } else if (callback_id & timerCallbackBase) {
        const auto *timer = vm->timerCallbacks.find(callback_id);
        if (!timer || (vm->cancelledTimers & (uint32_t{1} << TimerCallbacks::index(callback_id)))) {
            copyMessage("invalid config callback", error, error_capacity);
            return OMNI_ERR_INTERNAL;
        }
        function = {timer->ref, timer->declaration, false, true, timer->payload.reads};
    } else {
        if (callback_id >= vm->functions.size()) {
            copyMessage("invalid config callback", error, error_capacity);
            return OMNI_ERR_INTERNAL;
        }
        function = vm->functions[callback_id];
    }
    vm->context = context;
    vm->invoking = true;
    vm->location = function.declaration;
    vm->failure[0] = '\0';
    vm->rejected = false;
    vm->rearmedTimers = 0;
    vm->commands = 0;
    vm->storeWrites = 0;
    vm->storeUsed = false;
    vm->dwindleStaged = false;
    vm->logs = 0;
    vm->actions = 0;
    vm->tokenBytes = 0;
    const uint64_t allocations = trackConfigMetrics ? vm->allocations : 0;
    uint32_t previouslyCancelled = vm->cancelledTimers;
    omni_status status;
    try {
        lua_getref(vm->thread, function.ref);
        if (launch_result) {
            pushLaunchResult(vm->thread, *launch_result);
        }
        const bool hasContext = !function.timer || function.reads;
        if (hasContext) {
            pushContext(vm->thread, trigger, function.event, function.reads);
        }
        status = resumeConfig(*vm, hasContext + (launch_result != nullptr), cpu_budget_ns, error, error_capacity);
        if (lua_status(vm->thread) != LUA_OK) {
            lua_resetthread(vm->thread);
        } else {
            lua_settop(vm->thread, 0);
        }
    } catch (const InvalidSnapshot &) {
        lua_settop(vm->thread, 0);
        copyMessage("incomplete lookup snapshot", error, error_capacity);
        status = OMNI_ERR_INTERNAL;
    } catch (...) {
        lua_settop(vm->thread, 0);
        copyMessage("unable to run the callback within its heap limit", error, error_capacity);
        status = OMNI_ERR_MEMORY;
    }
    vm->context = nullptr;
    vm->invoking = false;
    if (vm->launchCallbacks.pending() && (!stats || status != OMNI_OK)) {
        vm->launchCallbacks.finish(vm->thread, false);
    }
    if (stats) {
        stats->location = vm->location;
        if constexpr (trackConfigMetrics) {
            stats->allocations = vm->allocations - allocations;
            stats->peak_bytes = vm->peak;
        }
        stats->cancelled_timers = vm->cancelledTimers & ~previouslyCancelled & ~vm->pendingTimers;
        stats->created_timers = vm->pendingTimers;
        stats->rearmed_timers = vm->rearmedTimers;
        stats->store_used = vm->storeUsed;
        stats->launches_staged = vm->launchCallbacks.pending();
    } else {
        if (vm->pendingTimers) {
            vm->finishTimers(vm->pendingTimers, false);
        }
        vm->rearmedTimers = 0;
    }
    return status;
}

omni_status omni_config_invoke(omni_config_vm *vm, uint32_t callback_id, omni_config_trigger trigger,
    uint64_t cpu_budget_ns, void *context, omni_config_stats *stats, char *error, size_t error_capacity) noexcept {
    return invokeConfig(vm, callback_id, trigger, nullptr, cpu_budget_ns, context, stats, error, error_capacity);
}

omni_status omni_config_invoke_launch_result(omni_config_vm *vm, uint32_t callback_id, omni_config_trigger trigger,
    const omni_config_launch_result *result, uint64_t cpu_budget_ns, void *context, omni_config_stats *stats,
    char *error, size_t error_capacity) noexcept {
    if (!result) {
        copyMessage("missing launch result", error, error_capacity);
        return OMNI_ERR_INTERNAL;
    }
    return invokeConfig(vm, callback_id, trigger, result, cpu_budget_ns, context, stats, error, error_capacity);
}

void omni_config_destroy(omni_config_vm *resident) noexcept {
    delete resident;
}

uint64_t omni_config_live_vm_count(void) noexcept {
    return liveVMs.load(std::memory_order_relaxed);
}

uint64_t omni_config_vm_entry_count(void) noexcept {
    return omni_detail::trackConfigMetrics ? vmEntries.load(std::memory_order_relaxed) : 0;
}
