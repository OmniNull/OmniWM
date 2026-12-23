// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

#include "ScriptHostInternal.h"
#include "OmniWMLuauCommon.h"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <string_view>
#include <time.h>
#include <unordered_map>

namespace {

using omni_detail::ScriptRuntime;

constexpr uint64_t unboundedBudget = UINT64_MAX / 2;
constexpr uint64_t maximumArm = 3600ull * 1000000000ull;

constexpr char prelude[] = R"(
ui = {}
local function element(kind, axis)
    return function(props)
        props.kind = kind
        if axis ~= nil then
            props.axis = axis
        end
        return props
    end
end
ui.row = element(0, 0)
ui.column = element(0, 1)
ui.stack = element(0, 2)
ui.box = element(1, nil)
ui.text = element(2, nil)
ui.symbol = element(3, nil)
ui.icon = element(4, nil)
ui.image = element(5, nil)
ui.progress = element(6, nil)
ui.shader = element(7, nil)
ui.slider = element(8, nil)
ui.path = element(9, nil)
ui.input = element(10, nil)
ui.glass = element(11, 2)
ui.shape = element(12, nil)
omniwm = { components = {} }
local componentHost = _omniComponentHost
_omniComponentHost = nil
local configured = {}
local configuredOrder = {}
local displays = setmetatable({}, { __mode = "k" })
local function setStatus(entry, status, message)
    componentHost.set(entry.metadata, "status", status)
    componentHost.set(entry.metadata, "error", status == "failed" and componentHost.message(message) or nil)
end
local function fail(entry, message)
    setStatus(entry, "failed", message)
end
local function equal(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for key, value in a do
        if not equal(value, b[key]) then return false end
    end
    for key in b do
        if a[key] == nil then return false end
    end
    return true
end
local function lifecycle(entry, name, previous)
    local fn = entry.definition and rawget(entry.definition, name)
    if fn == nil then return true end
    if type(fn) ~= "function" then
        fail(entry, name .. " must be a function")
        return false
    end
    local ok, result = componentHost.call(fn, entry.instance, previous)
    if not ok then fail(entry, result) end
    return ok
end
local function retire(entry)
    if entry.instance then
        lifecycle(entry, "deinit")
        componentHost.alive(entry.instance, false)
        entry.instance = nil
    end
end
componentHost.reloader(function(widgets)
    local selected = {}
    for _, widget in widgets do selected[widget] = true end
    local result = {}
    for id, entry in configured do
        if selected[entry.metadata.widget] then
            if entry.instance then
                table.insert(result, { entry.instance, rawget(entry.definition, "deinit") })
            end
            configured[id] = nil
        end
    end
    return result
end)
componentHost.receiver(function(instance)
    local entry = configured[instance.id]
    if entry and entry.instance == instance then return rawget(entry.definition, "receive") end
    return nil
end)
componentHost.configure(function(items)
    assert(type(items) == "table" and #items <= 64, "at most 64 components may be configured")
    local incoming = {}
    for _, item in items do
        assert(type(item.id) == "string" and #item.id > 0 and #item.id <= 128, "invalid component id")
        assert(type(item.widget) == "string" and #item.widget > 0, "invalid component widget")
        assert(not incoming[item.id], "duplicate component id")
        incoming[item.id] = item
    end
    for id, entry in configured do
        local nextItem = incoming[id]
        if not nextItem or nextItem.widget ~= entry.metadata.widget or (nextItem.enabled ~= false) ~= entry.metadata.enabled then
            retire(entry)
            configured[id] = nil
        end
    end
    local metadata = {}
    for _, item in items do
        local entry = configured[item.id]
        if not entry then
            entry = { metadata = table.freeze({
                id = item.id, widget = item.widget, title = item.title or item.widget,
                enabled = item.enabled ~= false, status = item.enabled == false and "disabled" or "ready",
                options = item.options or table.freeze({}),
            }) }
            configured[item.id] = entry
            if item.enabled ~= false then
                local ok, definition = pcall(componentHost.requireComponent, item.widget)
                if ok and type(definition) == "table" and type(rawget(definition, "views")) == "table" then
                    entry.definition = definition
                    entry.instance = table.freeze({ id = item.id, widget = item.widget, options = item.options or table.freeze({}),
                        state = {}, provider = table.freeze({ status = "stopped", state = table.freeze({}) }) })
                    componentHost.alive(entry.instance, true, item.provider == true, item.providerDeclared == true)
                    lifecycle(entry, "init")
                else
                    fail(entry, ok and "component must return a table with views" or definition)
                end
            end
        else
            componentHost.set(entry.metadata, "title", item.title or item.widget)
            componentHost.set(entry.metadata, "options", item.options or table.freeze({}))
            if entry.instance then componentHost.alive(entry.instance, true, item.provider == true, item.providerDeclared == true) end
            if entry.instance and not equal(entry.instance.options, item.options or {}) then
                local previous = entry.instance.options
                componentHost.set(entry.instance, "options", item.options or table.freeze({}))
                setStatus(entry, "ready", nil)
                lifecycle(entry, "options", previous)
            end
        end
        table.insert(metadata, entry.metadata)
    end
    configuredOrder = metadata
    componentHost.publish(table.freeze(metadata))
end, function(instance, message)
    local entry = configured[instance.id]
    if entry and entry.instance == instance then fail(entry, message) end
end)
local function context(entry, view, root)
    root = root or componentHost.context()
    local states = displays[root]
    if not states then
        states = setmetatable({}, { __mode = "k" })
        displays[root] = states
    end
    local state = states[entry.instance]
    if not state then state = {}; states[entry.instance] = state end
    return table.freeze({ data = root.data, select = root.select, format = root.format,
        state = state, instance = entry.instance, view = view })
end
local function prepareTree(tree, name, ctx)
    local child = table.clone(tree)
    rawset(child, "key", name)
    componentHost.tag(child, ctx)
    return child
end
componentHost.renderer(function(fn, ctx)
    local tree = fn(ctx)
    if tree == nil then return nil end
    assert(type(tree) == "table", "component view must return a ui element or nil")
    return prepareTree(tree, ctx.view.name, ctx)
end)
ui.component = function(props)
    assert(type(props) == "table" and type(props.id) == "string", "ui.component requires an instance id")
    componentHost.context()
    local wrapper = table.clone(props)
    wrapper.kind, wrapper.axis, wrapper.key = 0, 2, props.id
    for index in ipairs(wrapper) do wrapper[index] = nil end
    local entry = configured[props.id]
    if not entry or not entry.instance then return wrapper end
    local name = props.view or "compact"
    local views = rawget(entry.definition, "views")
    local fn = type(views) == "table" and type(name) == "string" and rawget(views, name)
    if type(fn) ~= "function" then fail(entry, "unknown component view"); return wrapper end
    local ok, inputs = pcall(componentHost.props, props.props)
    if not ok then fail(entry, inputs); return wrapper end
    for _, key in { "w", "h" } do
        local value = props[key]
        if value ~= nil and (type(value) ~= "number" or value ~= value or math.abs(value) == math.huge) then
            fail(entry, "component size offers must be finite numbers"); return wrapper
        end
    end
    local ctx = context(entry, table.freeze({ name = name, w = props.w, h = props.h, props = inputs }))
    wrapper[1] = componentHost.mount(fn, ctx)
    return wrapper
end
componentHost.activities(function(root)
    local result = {}
    for _, metadata in configuredOrder do
        local entry = configured[metadata.id]
        local fn = entry and entry.definition and rawget(entry.definition, "activity")
        if entry and entry.instance and fn ~= nil then
            if type(fn) == "function" then
                table.insert(result, { fn, context(entry, nil, root) })
            else
                fail(entry, "activity must be a function")
            end
        end
    end
    return result
end)
omniwm.components.activity = function(id)
    componentHost.context()
    local entry = configured[id]
    if not entry or not entry.instance then return nil end
    return componentHost.activity(entry.instance)
end

local sort = table.sort
local function ascending(a, b)
    return a < b
end
table.sort = function(list, comparator)
    if comparator == nil then
        sort(list, ascending)
    else
        sort(list, comparator)
    end
end
)";

void budgetHook(lua_State *L, int gc);

dispatch_queue_t watchdogQueue() {
    static dispatch_queue_t queue = dispatch_queue_create_with_target(
        "omniwm.script.watchdog",
        DISPATCH_QUEUE_SERIAL,
        dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0)
    );
    return queue;
}

void watchdogFired(void *context) {
    auto *vm = static_cast<ScriptRuntime *>(context);
    vm->pending.store(true, std::memory_order_release);
    std::atomic_thread_fence(std::memory_order_seq_cst);
    __atomic_store_n(&lua_callbacks(vm->main)->interrupt, budgetHook, __ATOMIC_RELAXED);
}

void armWatchdog(ScriptRuntime *vm, uint64_t afterNanoseconds) {
    dispatch_source_set_timer(
        vm->timer,
        dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(std::min(afterNanoseconds, maximumArm))),
        DISPATCH_TIME_FOREVER,
        0
    );
}

void disarmWatchdog(ScriptRuntime *vm) {
    dispatch_source_set_timer(vm->timer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
}

bool registerDataKeys(lua_State *L, omni_detail::ShellPackage &package, const char *keys, size_t length) {
    lua_createtable(L, 0, 64);
    int index = 0;
    size_t start = 0;
    for (size_t i = 0; i <= length; i++) {
        if (i < length && keys[i] != '\n') {
            continue;
        }
        if (i > start) {
            if (index == 64) {
                lua_pop(L, 1);
                return false;
            }
            lua_pushlstring(L, keys + start, i - start);
            lua_pushinteger(L, index);
            lua_rawset(L, -3);
            index++;
        }
        start = i + 1;
    }
    lua_rawgetfield(L, -1, "seconds");
    if (lua_isnumber(L, -1)) {
        package.secondsBit = 1ull << lua_tointeger(L, -1);
    }
    lua_pop(L, 1);
    lua_rawgetfield(L, -1, "components");
    if (lua_isnumber(L, -1)) {
        package.componentsBit = 1ull << lua_tointeger(L, -1);
    }
    lua_pop(L, 1);
    package.dataKeysRef = lua_ref(L, -1);
    lua_pop(L, 1);
    return true;
}

[[noreturn]] void raiseBudget(lua_State *L) {
    luaL_error(L, "script exceeded its CPU budget");
}

void budgetHook(lua_State *L, int gc) {
    if (gc >= 0) {
        return;
    }
    void *context;
    lua_getallocf(L, &context);
    auto *vm = static_cast<ScriptRuntime *>(context);
    if (vm == nullptr || !vm->inCall) {
        return;
    }
    if (vm->latched) {
        raiseBudget(L);
    }
    if (!vm->pending.exchange(false, std::memory_order_acq_rel)) {
        return;
    }
    uint64_t used = omni_detail::threadCPU() - vm->callStartCPU;
    if (used > vm->budget) {
        vm->latched = true;
        raiseBudget(L);
    }
    __atomic_store_n(&lua_callbacks(L)->interrupt, nullptr, __ATOMIC_RELAXED);
    std::atomic_thread_fence(std::memory_order_seq_cst);
    armWatchdog(vm, vm->budget - used);
}

void enableLuauFlags() {
    static std::once_flag once;
    std::call_once(once, [] {
        static const char *const enabled[] = {
            "LuauTableMoveTimeoutFix", "LuauCompileTableFoldFix", "LuauGcHeapShrinkFix", "LuauTableRobustOom",
            "LuauNewPointerEncode",
        };
        for (Luau::FValue<bool> *flag = Luau::FValue<bool>::list; flag != nullptr; flag = flag->next) {
            for (const char *name : enabled) {
                if (std::strcmp(flag->name, name) == 0) {
                    flag->value = true;
                }
            }
        }
    });
}

template <bool trackPeak>
void *allocate(void *ud, void *ptr, size_t oldSize, size_t newSize) {
    auto *vm = static_cast<ScriptRuntime *>(ud);
    if (newSize == 0) {
        std::free(ptr);
        vm->used -= oldSize;
        return nullptr;
    }
    if (newSize > oldSize && newSize - oldSize > vm->limit - vm->used) {
        return nullptr;
    }
    void *result = std::realloc(ptr, newSize);
    if (result != nullptr) {
        vm->used = vm->used - oldSize + newSize;
        if constexpr (trackPeak) {
            vm->peak = std::max(vm->peak, vm->used);
            vm->allocations++;
        }
    }
    return result;
}

struct FreeDeleter {
    void operator()(char *pointer) const { std::free(pointer); }
};

const std::string *preludeBytecode() {
    static std::once_flag once;
    static const std::string *bytecode = nullptr;
    try {
        std::call_once(once, [] {
            size_t size = 0;
            std::unique_ptr<char, FreeDeleter> compiled(luau_compile(prelude, sizeof prelude - 1, nullptr, &size));
            if (!compiled) {
                throw std::bad_alloc();
            }
            bytecode = new std::string(compiled.get(), size);
        });
    } catch (const std::bad_alloc &) {
        return nullptr;
    }
    return bytecode;
}

bool runPrelude(lua_State *L) {
    const std::string *bytecode = preludeBytecode();
    if (bytecode == nullptr || luau_load(L, "=prelude", bytecode->data(), bytecode->size(), 0) != 0) {
        return false;
    }
    return lua_pcall(L, 0, 0, 0) == LUA_OK;
}

constexpr size_t bytecodePayloadLimit = 8 << 20;
constexpr size_t bytecodeEntryLimit = 1024;

struct BytecodeEntry {
    BytecodeEntry(const char *source, size_t length) : source(source, length) {}

    const std::string source;
    std::once_flag once;
    std::shared_ptr<const std::string> bytecode;
};

struct BytecodeCache {
    std::mutex mutex;
    std::unordered_map<std::string_view, std::shared_ptr<BytecodeEntry>> entries;
    size_t payload = 0;

    void clear() {
        entries.clear();
        payload = 0;
    }

    bool owns(const std::shared_ptr<BytecodeEntry> &entry) const {
        auto found = entries.find(std::string_view(entry->source));
        return found != entries.end() && found->second == entry;
    }

    void admit(const std::shared_ptr<BytecodeEntry> &entry, size_t size) {
        entries.emplace(std::string_view(entry->source), entry);
        payload += size;
    }
};

BytecodeCache &bytecodeCache() {
    static BytecodeCache &cache = *new BytecodeCache;
    return cache;
}

std::shared_ptr<BytecodeEntry> bytecodeEntry(BytecodeCache &cache, const char *source, size_t length) {
    std::lock_guard<std::mutex> lock(cache.mutex);
    auto found = cache.entries.find(std::string_view(source, length));
    if (found != cache.entries.end()) {
        return found->second;
    }
    auto entry = std::make_shared<BytecodeEntry>(source, length);
    if (length <= bytecodePayloadLimit) {
        if (cache.payload + length > bytecodePayloadLimit || cache.entries.size() >= bytecodeEntryLimit) {
            cache.clear();
        }
        cache.admit(entry, length);
    }
    return entry;
}

void accountBytecode(BytecodeCache &cache, const std::shared_ptr<BytecodeEntry> &entry, size_t size) {
    std::lock_guard<std::mutex> lock(cache.mutex);
    if (!cache.owns(entry)) {
        return;
    }
    if (cache.payload + size <= bytecodePayloadLimit) {
        cache.payload += size;
        return;
    }
    cache.clear();
    if (entry->source.size() + size <= bytecodePayloadLimit) {
        cache.admit(entry, entry->source.size() + size);
    }
}

}

namespace omni_detail {

lua_State *openRuntime(ScriptRuntime &vm, size_t limit, void *userdata, bool trackPeak) {
    enableLuauFlags();
    vm.limit = limit;
    vm.main = lua_newstate(trackPeak ? allocate<true> : allocate<false>, &vm);
    if (vm.main != nullptr) {
        uint64_t key[4];
        arc4random_buf(key, sizeof key);
        lua_setpointerencodekey(vm.main, key[0], key[1], key[2], key[3]);
        lua_callbacks(vm.main)->userdata = userdata;
    }
    return vm.main;
}

void sandboxRuntime(ScriptRuntime &vm) {
    luaL_sandbox(vm.main);
    vm.thread = lua_newthread(vm.main);
    luaL_sandboxthread(vm.thread);
    vm.timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, watchdogQueue());
    if (vm.timer == nullptr) {
        throw std::bad_alloc();
    }
    dispatch_set_context(vm.timer, &vm);
    dispatch_source_set_event_handler_f(vm.timer, watchdogFired);
    disarmWatchdog(&vm);
    dispatch_activate(vm.timer);
}

void closeRuntime(ScriptRuntime &vm) noexcept {
    if (vm.timer != nullptr) {
        dispatch_source_cancel(vm.timer);
        dispatch_sync_f(watchdogQueue(), nullptr, [](void *) {});
        dispatch_release(vm.timer);
    }
    if (vm.main != nullptr) {
        try {
            lua_close(vm.main);
        } catch (...) {
        }
    }
}

lua_CompileOptions scriptCompileOptions() {
    static const char *const mutableGlobals[] = {"omniwm", nullptr};
    lua_CompileOptions options{};
    options.optimizationLevel = 1;
    options.debugLevel = 1;
    options.mutableGlobals = mutableGlobals;
    return options;
}

uint64_t threadCPU() noexcept {
    return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID);
}

std::shared_ptr<const std::string> compiledBytecode(omni_vm *vm, const char *source, size_t length) {
    try {
        BytecodeCache &cache = bytecodeCache();
        std::shared_ptr<BytecodeEntry> entry = bytecodeEntry(cache, source, length);
        std::call_once(entry->once, [&] {
            size_t size = 0;
            lua_CompileOptions options = scriptCompileOptions();
            captureCount(vm, &omni_capture_stats::bytecode_compiles);
            std::unique_ptr<char, FreeDeleter> compiled(
                luau_compile(entry->source.data(), entry->source.size(), &options, &size));
            if (!compiled) {
                throw std::bad_alloc();
            }
            auto bytecode = std::make_shared<const std::string>(compiled.get(), size);
            accountBytecode(cache, entry, size);
            entry->bytecode = std::move(bytecode);
        });
        return entry->bytecode;
    } catch (const std::bad_alloc &) {
        return nullptr;
    }
}

void copyMessage(const char *message, char *error, size_t capacity) {
    if (error == nullptr || capacity == 0) {
        return;
    }
    std::strncpy(error, message != nullptr ? message : "(no message)", capacity - 1);
    error[capacity - 1] = '\0';
}

void copyValueMessage(lua_State *L, int index, char *error, size_t capacity) {
    switch (lua_type(L, index)) {
    case LUA_TSTRING:
        copyMessage(lua_tostring(L, index), error, capacity);
        break;
    case LUA_TNUMBER: {
        char buffer[64];
        std::snprintf(buffer, sizeof buffer, "%.17g", lua_tonumber(L, index));
        copyMessage(buffer, error, capacity);
        break;
    }
    default:
        copyMessage("(non-string error)", error, capacity);
        break;
    }
}

CallScope::CallScope(ScriptRuntime *vm, uint64_t budget) : vm(vm) {
    uint64_t start = threadCPU();
    vm->pending.store(false, std::memory_order_release);
    __atomic_store_n(&lua_callbacks(vm->main)->interrupt, nullptr, __ATOMIC_RELAXED);
    if (budget != 0) {
        armWatchdog(vm, budget);
    }
    vm->latched = false;
    vm->budget = budget == 0 ? unboundedBudget : budget;
    vm->callStartCPU = start;
    vm->inCall = true;
}

CallScope::~CallScope() {
    disarmWatchdog(vm);
    vm->lastCallCPU = threadCPU() - vm->callStartCPU;
    vm->inCall = false;
    vm->pending.store(false, std::memory_order_release);
    __atomic_store_n(&lua_callbacks(vm->main)->interrupt, nullptr, __ATOMIC_RELAXED);
}

omni_status enforceBudget(ScriptRuntime *vm, omni_status status, char *error, size_t capacity) {
    if (status != OMNI_OK || vm->lastCallCPU <= vm->budget) {
        return status;
    }
    copyMessage("script exceeded its CPU budget", error, capacity);
    return OMNI_ERR_TIMEOUT;
}

omni_status finish(ScriptRuntime *vm, lua_State *L, int status, char *error, size_t capacity) {
    if (vm->latched) {
        copyValueMessage(L, -1, error, capacity);
        lua_settop(L, 0);
        return OMNI_ERR_TIMEOUT;
    }
    if (status == LUA_OK) {
        return OMNI_OK;
    }
    copyValueMessage(L, -1, error, capacity);
    lua_settop(L, 0);
    if (status == LUA_ERRMEM) {
        lua_gc(vm->main, LUA_GCCOLLECT, 0);
        return OMNI_ERR_MEMORY;
    }
    return OMNI_ERR_RUNTIME;
}

}

using namespace omni_detail;

omni_vm *omni_vm_create(size_t memory_limit_bytes, const char *data_keys, size_t data_keys_length) noexcept {
    std::unique_ptr<omni_vm> owned;
    try {
        owned = std::make_unique<omni_vm>();
        lua_State *L = openRuntime(*owned, memory_limit_bytes, owned.get(), false);
        if (L == nullptr) {
            return nullptr;
        }
        lua_callbacks(L)->useratom = shellAtom;
        luaL_openlibs(L);
        if (!registerDataKeys(L, owned->package, data_keys, data_keys_length)) {
            throw std::bad_alloc();
        }
        markTimeReads(L);
        installComponentHost(L, owned->package);
        if (!runPrelude(L)) {
            throw std::bad_alloc();
        }
        lua_getfield(L, LUA_GLOBALSINDEX, "ui");
        lua_pushcfunction(L, popoutAction, "popout");
        lua_setfield(L, -2, "popout");
        lua_pop(L, 1);
        lua_pushcfunction(L, encodeEntry, "encode");
        owned->package.encodeRef = lua_ref(L, -1);
        lua_pop(L, 1);
        lua_getglobal(L, "omniwm");
        lua_pushcfunction(L, runRequest, "run");
        lua_setfield(L, -2, "run");
        lua_pushcfunction(L, invokeFlexCommand, "invokeFlexCommand");
        lua_setfield(L, -2, "invokeFlexCommand");
        lua_pushcfunction(L, logMessage, "log");
        lua_setfield(L, -2, "log");
        lua_pushcfunction(L, assetReference, "asset");
        lua_setfield(L, -2, "asset");
        lua_pushcfunction(L, fontDataLookup, "fontData");
        lua_setfield(L, -2, "fontData");
        lua_setglobal(L, "omniwm");
        installFormat(L, owned->package);
        lua_pushcfunction(L, logMessage, "print");
        lua_setglobal(L, "print");
        lua_pushcfunction(L, requireModule, "require");
        lua_setglobal(L, "require");
        lua_newtable(L);
        owned->package.modulesRef = lua_ref(L, -1);
        lua_pop(L, 1);
        installJSON(L);
        installServices(L, owned->package);
        sandboxRuntime(*owned);
        return owned.release();
    } catch (...) {
        if (owned) {
            closeRuntime(*owned);
            destroyServices(owned.get());
        }
        return nullptr;
    }
}

template <typename Value, typename Read>
static omni_status readGlobal(omni_vm *vm, const char *name, int type, Value *out, Read read) noexcept {
    if (vm->inCall) {
        return OMNI_ERR_REENTRANT;
    }
    try {
        lua_State *L = vm->thread;
        lua_rawgetfield(L, LUA_GLOBALSINDEX, name);
        bool matches = lua_type(L, -1) == type;
        if (matches) {
            *out = read(L);
        }
        lua_pop(L, 1);
        return matches ? OMNI_OK : OMNI_ERR_RUNTIME;
    } catch (...) {
        return OMNI_ERR_INTERNAL;
    }
}

omni_status omni_vm_global_number(omni_vm *vm, const char *name, double *out) noexcept {
    return readGlobal(vm, name, LUA_TNUMBER, out, [](lua_State *L) { return lua_tonumber(L, -1); });
}

omni_status omni_vm_global_boolean(omni_vm *vm, const char *name, bool *out) noexcept {
    return readGlobal(vm, name, LUA_TBOOLEAN, out, [](lua_State *L) { return lua_toboolean(L, -1) != 0; });
}

omni_status omni_vm_global_function(omni_vm *vm, const char *name) noexcept {
    bool present = false;
    return readGlobal(vm, name, LUA_TFUNCTION, &present, [](lua_State *) { return true; });
}

omni_status omni_vm_add_module(omni_vm *vm, const char *path, size_t path_length, const char *source, size_t source_length) noexcept {
    if (vm->inCall) { return OMNI_ERR_REENTRANT; }
    try {
        std::string key(path, path_length);
        if (vm->package.modules.count(key) == 0 && vm->package.modules.size() >= vm->package.moduleLimit) {
            return OMNI_ERR_MEMORY;
        }
        vm->package.modules[key] = std::string(source, source_length);
        return OMNI_OK;
    } catch (...) {
        return OMNI_ERR_MEMORY;
    }
}

omni_status omni_vm_set_module_limit(omni_vm *vm, size_t limit) noexcept {
    if (vm->inCall) { return OMNI_ERR_REENTRANT; }
    if (limit == 0 || limit > 512 || limit < vm->package.modules.size()) { return OMNI_ERR_RUNTIME; }
    vm->package.moduleLimit = limit;
    return OMNI_OK;
}

bool omni_vm_module_matches(const omni_vm *vm, const char *path, size_t path_length, const char *source, size_t source_length) noexcept {
    if (vm->inCall) {
        return false;
    }
    try {
        auto found = vm->package.modules.find(std::string(path, path_length));
        return found != vm->package.modules.end() && found->second.size() == source_length
            && (source_length == 0 || std::memcmp(found->second.data(), source, source_length) == 0);
    } catch (...) {
        return false;
    }
}

void omni_vm_set_formatter(omni_vm *vm, omni_formatter formatter, void *context) noexcept {
    vm->formatter = formatter;
    vm->formatterContext = context;
}

void omni_vm_set_measurer(omni_vm *vm, omni_measurer measurer, void *context) noexcept {
    vm->measurer = measurer;
    vm->measurerContext = context;
}

namespace omni_detail {

int fontDataLookup(lua_State *L) {
    auto *vm = static_cast<omni_vm *>(lua_callbacks(L)->userdata);
    size_t familyLength = 0;
    size_t tagLength = 0;
    const char *family = luaL_checklstring(L, 1, &familyLength);
    const char *tag = luaL_checklstring(L, 2, &tagLength);
    const std::string_view familyView(family, familyLength);
    const std::string_view tagView(tag, tagLength);
    for (const auto &entry : vm->fontData) {
        if (entry.family == familyView && entry.tag == tagView) {
            lua_pushlstring(L, entry.data.data(), entry.data.size());
            return 1;
        }
    }
    lua_pushnil(L);
    return 1;
}

}

omni_status omni_vm_set_fonts(omni_vm *vm, const omni_font_family *families, size_t count) noexcept {
    if (vm->inCall) {
        return OMNI_ERR_REENTRANT;
    }
    constexpr size_t maximumId = OMNI_STYLE_FONT_MASK >> OMNI_STYLE_FONT_SHIFT;
    if (vm->loads != 0 || count > maximumId + 1 - OMNI_STYLE_FONT_CUSTOM || (count > 0 && families == nullptr)) {
        return OMNI_ERR_RUNTIME;
    }
    for (size_t i = 0; i < count; i++) {
        const omni_font_family &family = families[i];
        if (family.id < OMNI_STYLE_FONT_CUSTOM || family.id > maximumId || family.name == nullptr
            || family.length == 0 || family.length > OMNI_FONT_NAME_LIMIT) {
            return OMNI_ERR_RUNTIME;
        }
        for (size_t j = 0; j < family.length; j++) {
            unsigned char byte = static_cast<unsigned char>(family.name[j]);
            if (byte < 32 || byte == 127) {
                return OMNI_ERR_RUNTIME;
            }
        }
    }
    try {
        std::vector<std::pair<std::string, uint8_t>> fonts;
        fonts.reserve(count);
        for (size_t i = 0; i < count; i++) {
            fonts.emplace_back(std::string(families[i].name, families[i].length), families[i].id);
        }
        vm->fonts = std::move(fonts);
        return OMNI_OK;
    } catch (...) {
        return OMNI_ERR_MEMORY;
    }
}

omni_status omni_vm_set_font_data(omni_vm *vm, const omni_font_data *entries, size_t count) noexcept {
    if (vm->inCall) {
        return OMNI_ERR_REENTRANT;
    }
    if (vm->loads != 0 || (count > 0 && entries == nullptr)) {
        return OMNI_ERR_RUNTIME;
    }
    for (size_t i = 0; i < count; i++) {
        const omni_font_data &entry = entries[i];
        if (entry.family == nullptr || entry.family_length == 0 || entry.family_length > OMNI_FONT_NAME_LIMIT
            || entry.tag == nullptr || entry.tag_length != 4 || (entry.data == nullptr && entry.data_length != 0)
            || entry.data_length > (16u << 20)) {
            return OMNI_ERR_RUNTIME;
        }
        for (size_t j = 0; j < entry.family_length; j++) {
            unsigned char byte = static_cast<unsigned char>(entry.family[j]);
            if (byte < 32 || byte == 127) {
                return OMNI_ERR_RUNTIME;
            }
        }
        for (size_t j = 0; j < entry.tag_length; j++) {
            unsigned char byte = static_cast<unsigned char>(entry.tag[j]);
            if (byte < 32 || byte == 127) {
                return OMNI_ERR_RUNTIME;
            }
        }
    }
    try {
        std::vector<omni_vm::FontData> data;
        data.reserve(count);
        for (size_t i = 0; i < count; i++) {
            data.push_back({
                std::string(entries[i].family, entries[i].family_length),
                std::string(entries[i].tag, entries[i].tag_length),
                std::string(entries[i].data, entries[i].data_length),
            });
        }
        vm->fontData = std::move(data);
        return OMNI_OK;
    } catch (...) {
        return OMNI_ERR_MEMORY;
    }
}

omni_status omni_vm_destroy(omni_vm *vm) noexcept {
    if (vm == nullptr) {
        return OMNI_OK;
    }
    if (vm->inCall) {
        return OMNI_ERR_REENTRANT;
    }
    closeRuntime(*vm);
    destroyServices(vm);
    delete vm;
    return OMNI_OK;
}

omni_status omni_vm_load(omni_vm *vm, const char *chunk_name, const char *source, size_t source_length, uint64_t budget_ns, char *error, size_t error_capacity) noexcept {
    if (vm->inCall) {
        return OMNI_ERR_REENTRANT;
    }
    try {
        std::shared_ptr<const std::string> bytecode = compiledBytecode(vm, source, source_length);
        if (!bytecode) {
            copyMessage("compiler allocation failed", error, error_capacity);
            return OMNI_ERR_MEMORY;
        }
        lua_State *L = vm->thread;
        lua_settop(L, 0);
        vm->package.rootSource = chunk_name != nullptr && chunk_name[0] == '@' ? chunk_name + 1 : "";
        if (vm->loads > 0) {
            lua_setsafeenv(L, LUA_GLOBALSINDEX, false);
        }
        if (luau_load(L, chunk_name, bytecode->data(), bytecode->size(), 0) != 0) {
            copyValueMessage(L, -1, error, error_capacity);
            lua_settop(L, 0);
            return !bytecode->empty() && (*bytecode)[0] == 0 ? OMNI_ERR_COMPILE : OMNI_ERR_MEMORY;
        }
        vm->loads++;
        omni_status status;
        {
            CallScope scope(vm, budget_ns);
            status = finish(vm, L, lua_pcall(L, 0, 0, 0), error, error_capacity);
        }
        return enforceBudget(vm, status, error, error_capacity);
    } catch (...) {
        copyMessage("unexpected exception", error, error_capacity);
        return OMNI_ERR_INTERNAL;
    }
}

void omni_vm_collect(omni_vm *vm) noexcept {
    try {
        lua_gc(vm->main, LUA_GCCOLLECT, 0);
    } catch (...) {
    }
}

size_t omni_vm_bytes_in_use(const omni_vm *vm) noexcept {
    return vm->used;
}
