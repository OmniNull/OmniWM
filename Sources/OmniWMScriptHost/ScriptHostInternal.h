// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

#pragma once

#include "OmniWMLuau.h"
#include "OmniWMScriptHost.h"

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <dispatch/dispatch.h>
#include <memory>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

struct omni_instance;

namespace omni_detail {

struct InternTable {
    std::vector<char> arena;
    std::vector<uint32_t> offsets{0};
    std::vector<uint32_t> lengths{0};
    std::vector<uint32_t> slotIds;
    std::vector<uint64_t> slotHashes;
    uint32_t count = 0;

    uint32_t intern(const char *s, size_t length, bool &added);
    void rehash(size_t capacity);
};

struct ServiceState;

struct ShellPackage {
    ServiceState *services = nullptr;
    InternTable strings;
    std::vector<uint8_t> pendingStrings;
    uint32_t pendingCount = 0;
    uint32_t epoch = 0;
    int encodeRef = LUA_NOREF;
    int dataKeysRef = LUA_NOREF;
    int modulesRef = LUA_NOREF;
    int formatRef = LUA_NOREF;
    int componentConfigRef = LUA_NOREF;
    int componentListRef = LUA_NOREF;
    int componentTreesRef = LUA_NOREF;
    int componentOwnerRef = LUA_NOREF;
    int componentOwnersRef = LUA_NOREF;
    int componentFailureRef = LUA_NOREF;
    int componentRenderRef = LUA_NOREF;
    int componentActivitiesRef = LUA_NOREF;
    int componentRetireRef = LUA_NOREF;
    int componentReceiverRef = LUA_NOREF;
    uint32_t componentRequireDepth = 0;
    uint64_t componentRevision = 1;
    uint32_t nextAction = 1;
    size_t moduleLimit = 64;
    std::string rootSource;
    bool hasComponentTrees = false;
    uint64_t secondsBit = 0;
    uint64_t componentsBit = 0;
    uint64_t barBit = 0;
    std::unordered_map<std::string, std::string> modules;
    std::unordered_map<const std::string *, std::vector<const std::string *>> moduleDependencies;
    std::vector<const std::string *> rootModules;
    std::vector<omni_instance *> instances;
    std::vector<uint16_t> generations;
};

struct ProblemOrigin {
    uint32_t owner = 0;
    uint32_t instance = 0;
    uint64_t view = 0;

    bool operator==(const ProblemOrigin &other) const {
        return owner == other.owner && instance == other.instance && view == other.view;
    }
};

struct ScriptProblem {
    std::string message;
    std::vector<ProblemOrigin> origins;

    void note(const ProblemOrigin &origin) {
        if (std::find(origins.begin(), origins.end(), origin) == origins.end()) { origins.push_back(origin); }
    }
};

struct ScriptProblems {
    std::vector<std::pair<uint64_t, size_t>> keys;
    std::vector<ScriptProblem> found;
    std::vector<ScriptProblem> kept;
    std::vector<std::string> evaluated;
    std::vector<std::string> listed;
    uint64_t revision = 0;
    ProblemOrigin origin;

    bool isNew(uint64_t key) {
        auto known = std::find_if(keys.begin(), keys.end(), [&](const auto &entry) { return entry.first == key; });
        if (known == keys.end()) { return found.size() < OMNI_PROBLEM_LIMIT && keys.size() < 4 * OMNI_PROBLEM_LIMIT; }
        found[known->second].note(origin);
        return false;
    }

    void add(uint64_t key, std::string message) {
        ScriptProblem &problem = entry(found, std::move(message));
        problem.note(origin);
        keys.emplace_back(key, &problem - found.data());
        revision++;
    }

    void recheck() {
        for (ScriptProblem &problem : found) {
            ScriptProblem &same = entry(kept, std::move(problem.message));
            for (const ProblemOrigin &origin : problem.origins) { same.note(origin); }
        }
        found.clear();
        keys.clear();
    }

    template <typename Predicate>
    void drop(Predicate matches) {
        for (ScriptProblem &problem : kept) {
            auto gone = std::remove_if(problem.origins.begin(), problem.origins.end(), matches);
            problem.origins.erase(gone, problem.origins.end());
        }
        auto gone = std::remove_if(kept.begin(), kept.end(), [](const ScriptProblem &problem) { return problem.origins.empty(); });
        if (gone != kept.end()) { revision++; }
        kept.erase(gone, kept.end());
    }

    static ScriptProblem &entry(std::vector<ScriptProblem> &problems, std::string message) {
        auto same = std::find_if(problems.begin(), problems.end(), [&](const ScriptProblem &problem) {
            return problem.message == message;
        });
        if (same != problems.end()) { return *same; }
        problems.push_back({std::move(message), {}});
        return problems.back();
    }
};

struct ScriptRuntime {
    lua_State *main = nullptr;
    lua_State *thread = nullptr;
    size_t limit = 0;
    size_t used = 0;
    size_t peak = 0;
    uint64_t allocations = 0;
    uint64_t budget = 0;
    uint64_t callStartCPU = 0;
    uint64_t lastCallCPU = 0;
    bool inCall = false;
    bool latched = false;
    std::atomic<bool> pending{false};
    dispatch_source_t timer = nullptr;
};

}

struct omni_vm : omni_detail::ScriptRuntime {
    uint32_t loads = 0;
    uint32_t encodeSteps = 0;
    omni_formatter formatter = nullptr;
    void *formatterContext = nullptr;
    omni_measurer measurer = nullptr;
    void *measurerContext = nullptr;
    std::vector<std::pair<std::string, uint8_t>> fonts;
    std::vector<std::string> unknownFonts;
    bool longFontReported = false;
    omni_detail::ScriptProblems problems;
    omni_detail::ShellPackage package;
    omni_capture_stats capture{};
    omni_owner_token clickGrant{};
};

namespace omni_detail {

static_assert(sizeof(omni_capture_stats) <= 256);

inline void captureCount(omni_vm *vm, uint64_t omni_capture_stats::*field, uint64_t amount = 1) noexcept {
    if (vm->capture.capture_id != 0) {
        uint64_t &value = vm->capture.*field;
        value = amount > UINT64_MAX - value ? UINT64_MAX : value + amount;
    }
}

inline void captureCount(lua_State *L, uint64_t omni_capture_stats::*field, uint64_t amount = 1) noexcept {
    captureCount(static_cast<omni_vm *>(lua_callbacks(L)->userdata), field, amount);
}

struct CallScope {
    ScriptRuntime *vm;

    CallScope(ScriptRuntime *vm, uint64_t budget);
    CallScope(omni_vm *vm, uint64_t budget) : CallScope(static_cast<ScriptRuntime *>(vm), budget) {
        vm->encodeSteps = 0;
    }
    ~CallScope();
};

lua_State *openRuntime(ScriptRuntime &vm, size_t limit, void *userdata, bool trackPeak);
void sandboxRuntime(ScriptRuntime &vm);
void closeRuntime(ScriptRuntime &vm) noexcept;
omni_status finish(ScriptRuntime *vm, lua_State *L, int status, char *error, size_t capacity);
omni_status enforceBudget(ScriptRuntime *vm, omni_status status, char *error, size_t capacity);
void copyMessage(const char *message, char *error, size_t capacity);
void copyValueMessage(lua_State *L, int index, char *error, size_t capacity);
uint64_t threadCPU() noexcept;
lua_CompileOptions scriptCompileOptions();
std::shared_ptr<const std::string> compiledBytecode(omni_vm *vm, const char *source, size_t length);
int16_t shellAtom(lua_State *L, const char *s, size_t length);
int encodeEntry(lua_State *L);
int popoutAction(lua_State *L);
int runRequest(lua_State *L);
int invokeFlexCommand(lua_State *L);
int logMessage(lua_State *L);
void installFormat(lua_State *L, ShellPackage &package);
int requireModule(lua_State *L);
void markTimeReads(lua_State *L);
void installComponentHost(lua_State *L, ShellPackage &package);
int assetReference(lua_State *L);
bool encodeValue(lua_State *L, int index, std::vector<uint8_t> &output, size_t limit, std::string &error);
struct NativeBudgetExceeded {};
enum class BudgetTrip : bool { raiseLuaError, throwNative };
bool encodeJSONValue(lua_State *L, int index, std::vector<uint8_t> &output, size_t limit, std::string &error, bool shellNumbers = false,
    BudgetTrip trip = BudgetTrip::raiseLuaError);
bool decodeJSONValue(lua_State *L, const char *bytes, size_t length, bool readonly, std::string &error);
bool isJSONNull(lua_State *L, int index);
void pushJSONNull(lua_State *L);
void markJSONArray(lua_State *L, int index);
void installJSON(lua_State *L);
bool pushEncodedValue(lua_State *L, const uint8_t *bytes, size_t length, bool preserveNull, int depthLimit = -1);
struct ScriptSource {
    uint32_t display = OMNI_NO_DISPLAY;
    omni_view view = OMNI_VIEW_NONE;
    uint64_t surface = 0;
};

struct ScriptSourceScope {
    lua_State *L;
    ScriptSource previous;

    ScriptSourceScope(lua_State *L, ScriptSource source);
    ~ScriptSourceScope();
};

omni_owner_token scriptOwner(lua_State *L);
uint32_t scriptDisplay(lua_State *L);
ScriptSource scriptSource(lua_State *L);
bool scriptIsWindowUIHandler(lua_State *L);
void retireWindowRequests(omni_vm *vm, uint32_t display);
bool scriptOwnerIsLive(lua_State *L);
bool scriptDisplayIsLive(omni_vm *vm, uint32_t display);
void setScriptDisplay(lua_State *L, uint32_t display);
omni_owner_token switchScriptOwner(lua_State *L, int context);
void restoreScriptOwner(lua_State *L, omni_owner_token owner);
bool isServiceCall(omni_vm *vm);
void queueServiceMessage(lua_State *L, omni_message_kind kind, const char *text, size_t length);
void componentServiceOwner(lua_State *L, int object, bool alive, bool provider = false, bool declared = false);
void clearStoreSeeds(omni_vm *vm);
void invalidateOwner(omni_vm *vm, omni_owner_token owner);
void recordResourceRead(lua_State *L, omni_owner_token owner, omni_resource_id id);
void invalidateResourceReaders(omni_vm *vm, omni_owner_token owner, omni_resource_id id);
bool resourceImage(lua_State *L, int index, std::string &recipe);
void pushResourceDrag(lua_State *L, int index);
bool publishedDrag(omni_vm *vm, uint32_t display, omni_view view, uint32_t declaration, uint32_t action);
omni_status reserveDrag(omni_vm *vm, uint32_t display, omni_view view, uint32_t declaration, uint32_t action, uint64_t source, omni_owner_token *owner, uint64_t *id, omni_resource_id *resources, size_t resourceCapacity, size_t *count, char *error, size_t errorCapacity);
bool desktopAnchor(omni_vm *vm, omni_owner_token owner, ScriptSource source, const char *key, size_t length, omni_desktop_anchor &anchor, std::string &error);
bool pushPublishedAction(omni_vm *vm, uint32_t display, omni_view view, uint32_t action, lua_State *L, omni_owner_token &owner);
omni_status reserveDrop(omni_vm *vm, uint32_t display, omni_view view, uint32_t action, uint64_t source, omni_owner_token *owner, uint64_t *id, char *error, size_t capacity);
void retireRenderOwner(omni_vm *vm, omni_owner_token owner);
void installServices(lua_State *L, ShellPackage &package);
void destroyServices(omni_vm *vm) noexcept;

}
