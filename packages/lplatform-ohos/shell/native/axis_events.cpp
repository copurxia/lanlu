// lanlu ohos: 轴事件（鼠标滚轮 + 触摸板滑动 + 惯性 coasting）原生节点通道。
//
// 对齐 QPA（qohosnativeaxiseventhandler / qembeddedwindownode）与 horizon-ohos
// 在同一 2in1 设备上验证过的做法：
//   * ArkTS 侧创建 NodeContent，用 ContentSlot 挂进页面；
//   * 原生侧建一个全尺寸透明 ARKUI_NODE_STACK 节点（HIT_TEST_MODE_TRANSPARENT，
//     不挡底层 XComponent 的鼠标/键盘），通过 OH_ArkUI_NodeContent_AddNode 挂上去，
//     在原生节点上注册 NODE_ON_AXIS 与 NODE_ON_COASTING_AXIS_EVENT；
//   * 直接读取 ArkUI_UIInputEvent 的 toolType / sourceType / action / vx / vy /
//     scrollStep / pinch / 局部与屏幕坐标；
//   * coasting 事件沿用最近一次 axis 的坐标，toolType 固定 TOUCHPAD（与 QPA 相同）。
//
// 为什么不能直接在 ArkTS 的 XComponent 上注册：实测 ArkTS 创建的节点不支持
// NDK 节点事件（GetAttachedNodeHandleById / registerNodeEvent 返回错误），且
// ArkTS .onAxisEvent 在本机（PC/2in1）注入的滚轮/触摸板事件下不触发，也没有
// coasting 事件 API。窗口鼠标过滤器的 AXIS 通道保留为手机等设备的兜底；原生
// 节点通道活跃时由 component_axis_active 去重。
#include <arkui/native_interface.h>
#include <arkui/native_node.h>
#include <arkui/native_node_napi.h>
#include <arkui/native_type.h>
#include <arkui/ui_input_event.h>
#include <napi/native_api.h>

#include <cmath>
#include <cstdio>
#include <cstdint>
#include <atomic>

extern "C" int lanlu_push_input(int action, float x, float y, int key);
extern "C" int lanlu_lwp_send_pointer_local(int action, float x, float y, int button);
extern "C" void lanlu_set_component_axis_recent(void);
extern "C" void lanlu_axis_probe_ex(int channel, int action, int tool, int source_type,
    double vx, double vy, double step, double pinch,
    double x, double y, double dx, double dy, double density);

static ArkUI_NativeNodeAPI_1* g_node_api = nullptr;
static std::atomic<double> g_axis_density{1.0};
static std::atomic<int> g_axis_registered{0};
static std::atomic<int> g_axis_register_tries{0};

// ArkTS ContentSlot 绑定的原生透明叠加层节点
static ArkUI_NodeContentHandle g_axis_content = nullptr;
static ArkUI_NodeHandle g_axis_node = nullptr;
static bool g_axis_receiver_added = false;
static bool g_axis_axis_registered = false;
static bool g_axis_coast_registered = false;
// 节点查找兜底（ArkTS 节点路径，实测不可用，保留诊断/旧版本兼容）
static ArkUI_NodeHandle g_fallback_node = nullptr;
static bool g_fallback_receiver_added = false;
static bool g_fallback_axis_registered = false;
static bool g_fallback_coast_registered = false;

// 最近一次轴事件的坐标与 scrollStep（coasting 事件本身不带坐标，QPA 同样缓存复用）
static double g_last_x = 0.0, g_last_y = 0.0, g_last_dx = 0.0, g_last_dy = 0.0;
static int32_t g_last_scroll_step = 0;
static bool g_have_axis_pos = false;

// 同一事件可能被多个注册节点收到（或双通道同时到达）：按事件时间戳去重
static int64_t g_last_dispatch_time = 0;
static int g_last_dispatch_kind = -1;

static bool axis_ensure_node_api() {
    if (g_node_api != nullptr) return true;
    g_node_api = reinterpret_cast<ArkUI_NativeNodeAPI_1*>(
        OH_ArkUI_QueryModuleInterfaceByName(ARKUI_NATIVE_NODE, "ArkUI_NativeNodeAPI_1"));
    if (g_node_api == nullptr) return false;
    if (g_node_api->createNode == nullptr || g_node_api->setAttribute == nullptr ||
        g_node_api->addNodeEventReceiver == nullptr || g_node_api->registerNodeEvent == nullptr) {
        g_node_api = nullptr;
        return false;
    }
    return true;
}

/* 引擎滚动模型：pointer_axis 的 dy/dx 为"刻度"，1 刻度 = 72 逻辑 px。
 * - 触摸板：ArkUI 给的是物理 px 增量，QPA 取反（自然滚动）。
 *   引擎逻辑坐标 = 物理 px / density，所以 1:1 像素滚动 → -(v / density) / 72。
 * - 鼠标滚轮：value 为角度增量（含 scrollStep 配置），对齐 QPA 的
 *   angle = clamp(value * -10, ±120)，120 角度 = 1 刻度。
 * - coasting 与触摸板同量纲，走同一触摸板换算。 */
static void lanlu_dispatch_axis_ticks(double vx, double vy, int tool, int scroll_step,
    double density) {
    const double d = density > 0.0 ? density : 1.0;
    int eff = tool;
    if (eff != UI_INPUT_EVENT_TOOL_TYPE_TOUCHPAD && eff != UI_INPUT_EVENT_TOOL_TYPE_MOUSE) {
        // 个别设备 toolType 缺省时按 scrollStep 区分：滚轮配置 >0 即鼠标滚轮
        eff = scroll_step > 0 ? UI_INPUT_EVENT_TOOL_TYPE_MOUSE : UI_INPUT_EVENT_TOOL_TYPE_TOUCHPAD;
    }
    if (std::fabs(vx) < 1e-6 && std::fabs(vy) < 1e-6) return;
    double dx_ticks = 0.0;
    double dy_ticks = 0.0;
    if (eff == UI_INPUT_EVENT_TOOL_TYPE_TOUCHPAD) {
        dx_ticks = -(vx / d) / 72.0;
        dy_ticks = -(vy / d) / 72.0;
    } else {
        double ay = -vy * 10.0;
        if (ay > 120.0) ay = 120.0;
        if (ay < -120.0) ay = -120.0;
        double ax = -vx * 10.0;
        if (ax > 120.0) ax = 120.0;
        if (ax < -120.0) ax = -120.0;
        dy_ticks = ay / 120.0;
        dx_ticks = ax / 120.0;
    }
    if (std::fabs(dx_ticks) < 1e-9 && std::fabs(dy_ticks) < 1e-9) return;
    lanlu_set_component_axis_recent();
    // lwp_client action=13：y=0 垂直 / y=1 水平（字段 value 放刻度）
    if (std::fabs(dy_ticks) > 1e-9) lanlu_push_input(13, (float)dy_ticks, 0.0f, 0);
    if (std::fabs(dx_ticks) > 1e-9) lanlu_push_input(13, (float)dx_ticks, 1.0f, 0);
}

static void lanlu_axis_node_receiver(ArkUI_NodeEvent* node_event) {
    if (node_event == nullptr) return;
    const ArkUI_NodeEventType type = OH_ArkUI_NodeEvent_GetEventType(node_event);
    const double dens = g_axis_density.load(std::memory_order_relaxed);

    if (type == NODE_ON_AXIS) {
        ArkUI_UIInputEvent* in = OH_ArkUI_NodeEvent_GetInputEvent(node_event);
        if (in == nullptr) return;
        if (OH_ArkUI_UIInputEvent_GetType(in) != ARKUI_UIINPUTEVENT_TYPE_AXIS) return;
        const int32_t tool = OH_ArkUI_UIInputEvent_GetToolType(in);
        const int32_t src = OH_ArkUI_UIInputEvent_GetSourceType(in);
        const int32_t action = OH_ArkUI_AxisEvent_GetAxisAction(in);
        const double vx = OH_ArkUI_AxisEvent_GetHorizontalAxisValue(in);
        const double vy = OH_ArkUI_AxisEvent_GetVerticalAxisValue(in);
        const int32_t step = OH_ArkUI_AxisEvent_GetScrollStep(in);
        const double pinch = OH_ArkUI_AxisEvent_GetPinchAxisScaleValue(in);
        const double x = OH_ArkUI_PointerEvent_GetX(in);
        const double y = OH_ArkUI_PointerEvent_GetY(in);
        const double dx = OH_ArkUI_PointerEvent_GetDisplayX(in);
        const double dy = OH_ArkUI_PointerEvent_GetDisplayY(in);
        const int64_t et = OH_ArkUI_UIInputEvent_GetEventTime(in);
        if (et != 0 && et == g_last_dispatch_time && g_last_dispatch_kind == 0) return;
        g_last_dispatch_time = et;
        g_last_dispatch_kind = 0;
        g_last_x = x; g_last_y = y; g_last_dx = dx; g_last_dy = dy;
        g_last_scroll_step = step;
        g_have_axis_pos = true;
        lanlu_axis_probe_ex(0, action, tool, src, vx, vy, (double)step, pinch, x, y, dx, dy, dens);
        // 仅捏合（无滚动分量）：与 QPA 一致，不向滚动链路投递 0 轴事件
        if (std::fabs(vx) < 1e-6 && std::fabs(vy) < 1e-6) return;
        lanlu_set_component_axis_recent();
        // 同步指针位置（原生 ArkUI 坐标已是物理 px）：触摸板双指滑动时指针不动，
        // 命中测试仍要用当前指针所在滚动区；与 ArkTS onMouse 同一通道（action=10）。
        lanlu_lwp_send_pointer_local(10, (float)x, (float)y, 0);
        lanlu_dispatch_axis_ticks(vx, vy, tool, step, dens);
        return;
    }

    if (type == NODE_ON_COASTING_AXIS_EVENT) {
        ArkUI_UIInputEvent* in = OH_ArkUI_NodeEvent_GetInputEvent(node_event);
        if (in == nullptr) return;
        ArkUI_CoastingAxisEvent* ce = OH_ArkUI_UIInputEvent_GetCoastingAxisEvent(in);
        if (ce == nullptr) return;
        const ArkUI_CoastingAxisEventPhase phase = OH_ArkUI_CoastingAxisEvent_GetPhase(ce);
        const float cdx = OH_ArkUI_CoastingAxisEvent_GetDeltaX(ce);
        const float cdy = OH_ArkUI_CoastingAxisEvent_GetDeltaY(ce);
        const int64_t et = OH_ArkUI_CoastingAxisEvent_GetEventTime(ce);
        if (et != 0 && et == g_last_dispatch_time && g_last_dispatch_kind == 1) return;
        g_last_dispatch_time = et;
        g_last_dispatch_kind = 1;
        if (!g_have_axis_pos) return;   // 与 QPA 一致：没有最近坐标时忽略 coasting
        lanlu_axis_probe_ex(1, (int)phase, UI_INPUT_EVENT_TOOL_TYPE_TOUCHPAD, 0,
            (double)cdx, (double)cdy, (double)g_last_scroll_step, 0.0,
            g_last_x, g_last_y, g_last_dx, g_last_dy, dens);
        if (std::fabs((double)cdx) < 1e-6 && std::fabs((double)cdy) < 1e-6) return;
        lanlu_dispatch_axis_ticks((double)cdx, (double)cdy, UI_INPUT_EVENT_TOOL_TYPE_TOUCHPAD,
            g_last_scroll_step, dens);
        return;
    }
}

static void axis_set_overlay_attrs(ArkUI_NodeHandle node) {
    if (g_node_api == nullptr || g_node_api->setAttribute == nullptr) return;
    ArkUI_NumberValue v;
    v.f32 = 100.0f;
    ArkUI_AttributeItem item = {&v, 1, nullptr, nullptr};
    g_node_api->setAttribute(node, NODE_WIDTH_PERCENT, &item);
    g_node_api->setAttribute(node, NODE_HEIGHT_PERCENT, &item);
    ArkUI_NumberValue ht;
    // Transparent：节点自身仍能收到事件，但不阻挡底层 XComponent 的点击/键盘/焦点
    ht.i32 = ARKUI_HIT_TEST_MODE_TRANSPARENT;
    ArkUI_AttributeItem hti = {&ht, 1, nullptr, nullptr};
    g_node_api->setAttribute(node, NODE_HIT_TEST_BEHAVIOR, &hti);
}

static void axis_cleanup_overlay_events(ArkUI_NodeHandle node) {
    if (g_node_api == nullptr || node == nullptr) return;
    if (g_axis_coast_registered && g_node_api->unregisterNodeEvent != nullptr) {
        g_node_api->unregisterNodeEvent(node, NODE_ON_COASTING_AXIS_EVENT);
    }
    if (g_axis_axis_registered && g_node_api->unregisterNodeEvent != nullptr) {
        g_node_api->unregisterNodeEvent(node, NODE_ON_AXIS);
    }
    if (g_axis_receiver_added && g_node_api->removeNodeEventReceiver != nullptr) {
        g_node_api->removeNodeEventReceiver(node, lanlu_axis_node_receiver);
    }
    g_axis_coast_registered = false;
    g_axis_axis_registered = false;
    g_axis_receiver_added = false;
}

static int axis_register_events_on(ArkUI_NodeHandle node, int* axis_rc_out, int* coast_rc_out) {
    if (g_node_api == nullptr || node == nullptr) return -1;
    int axis_rc = g_axis_axis_registered ? 0 : -1;
    int coast_rc = g_axis_coast_registered ? 0 : -1;
    if (!g_axis_receiver_added) {
        const int32_t rec = g_node_api->addNodeEventReceiver(node, lanlu_axis_node_receiver);
        if (rec != 0) {
            if (axis_rc_out != nullptr) *axis_rc_out = axis_rc;
            if (coast_rc_out != nullptr) *coast_rc_out = coast_rc;
            return rec;
        }
        g_axis_receiver_added = true;
    }
    if (!g_axis_axis_registered) {
        axis_rc = g_node_api->registerNodeEvent(node, NODE_ON_AXIS, 0, nullptr);
        if (axis_rc == 0) g_axis_axis_registered = true;
    }
    if (axis_rc == 0 && !g_axis_coast_registered) {
        coast_rc = g_node_api->registerNodeEvent(node, NODE_ON_COASTING_AXIS_EVENT, 0, nullptr);
        if (coast_rc == 0) g_axis_coast_registered = true;
    }
    if (axis_rc_out != nullptr) *axis_rc_out = axis_rc;
    if (coast_rc_out != nullptr) *coast_rc_out = coast_rc;
    return axis_rc == 0 ? 0 : axis_rc;
}

/* 由 ArkTS 调用：传入 ContentSlot 使用的 NodeContent，原生创建透明 Stack 叠加层并挂载。
 * 返回 0 表示节点已经挂上（轴事件注册失败时 registerAxisListener 会继续重试）。 */
extern "C" __attribute__((visibility("default")))
int lanlu_set_axis_overlay_content(napi_env env, napi_value value) {
    if (g_axis_node != nullptr) return 0;
    if (env == nullptr || value == nullptr) return -1;
    if (!axis_ensure_node_api()) return -1;
    ArkUI_NodeContentHandle content = nullptr;
    const int32_t get_rc = OH_ArkUI_GetNodeContentFromNapiValue(env, value, &content);
    if (get_rc != 0 || content == nullptr) {
        lanlu_axis_probe_ex(10, -2, get_rc, -1, 0.0, 0.0, 0.0, 0.0,
            0.0, 0.0, 0.0, 0.0, g_axis_density.load());
        return -2;
    }
    ArkUI_NodeHandle node = g_node_api->createNode(ARKUI_NODE_STACK);
    if (node == nullptr) {
        lanlu_axis_probe_ex(10, -3, get_rc, -1, 0.0, 0.0, 0.0, 0.0,
            0.0, 0.0, 0.0, 0.0, g_axis_density.load());
        return -3;
    }
    axis_set_overlay_attrs(node);
    int axis_rc = -1, coast_rc = -1;
    const int rec = axis_register_events_on(node, &axis_rc, &coast_rc);
    // 先注册再挂树（与 horizon BindRawNode 顺序一致；节点在树上后也可重试）
    const int32_t add_rc = OH_ArkUI_NodeContent_AddNode(content, node);
    if (add_rc != 0) {
        axis_cleanup_overlay_events(node);
        if (g_node_api->disposeNode != nullptr) g_node_api->disposeNode(node);
        lanlu_axis_probe_ex(10, -4, get_rc, add_rc, (double)rec, (double)axis_rc,
            (double)coast_rc, 0.0, 0.0, 0.0, 0.0, 0.0, g_axis_density.load());
        return -4;
    }
    g_axis_content = content;
    g_axis_node = node;
    const int ok = (rec == 0 && axis_rc == 0) ? 0 : -5;
    if (ok == 0) g_axis_registered.store(1, std::memory_order_release);
    lanlu_axis_probe_ex(10, ok, get_rc, add_rc, (double)rec, (double)axis_rc,
        (double)coast_rc, 0.0, 0.0, 0.0, 0.0, 0.0, g_axis_density.load());
    return 0;
}

/* 节点查找兜底（ArkTS 节点路径；失败时清掉已挂的 receiver，避免重试叠加）。 */
static int lanlu_try_register_node(const char* id, int* axis_rc_out, int* coast_rc_out) {
    ArkUI_NodeHandle node = nullptr;
    const int32_t lookup = OH_ArkUI_NodeUtils_GetAttachedNodeHandleById(id, &node);
    if (lookup != 0 || node == nullptr) return lookup != 0 ? lookup : -1;
    if (g_fallback_node == node &&
        g_fallback_axis_registered && g_fallback_coast_registered) {
        if (axis_rc_out != nullptr) *axis_rc_out = 0;
        if (coast_rc_out != nullptr) *coast_rc_out = 0;
        return 0;
    }
    if (g_fallback_node != nullptr && g_fallback_node != node) {
        // 换节点前清理旧节点上的注册
        if (g_node_api->unregisterNodeEvent != nullptr) {
            if (g_fallback_coast_registered) {
                g_node_api->unregisterNodeEvent(g_fallback_node, NODE_ON_COASTING_AXIS_EVENT);
            }
            if (g_fallback_axis_registered) {
                g_node_api->unregisterNodeEvent(g_fallback_node, NODE_ON_AXIS);
            }
        }
        if (g_fallback_receiver_added && g_node_api->removeNodeEventReceiver != nullptr) {
            g_node_api->removeNodeEventReceiver(g_fallback_node, lanlu_axis_node_receiver);
        }
        g_fallback_receiver_added = false;
        g_fallback_axis_registered = false;
        g_fallback_coast_registered = false;
        g_fallback_node = nullptr;
    }
    g_fallback_node = node;
    if (!g_fallback_receiver_added) {
        const int32_t rec = g_node_api->addNodeEventReceiver(node, lanlu_axis_node_receiver);
        if (rec != 0) {
            g_fallback_node = nullptr;
            return rec;
        }
        g_fallback_receiver_added = true;
    }
    if (!g_fallback_axis_registered) {
        const int32_t axis_rc = g_node_api->registerNodeEvent(node, NODE_ON_AXIS, 0, nullptr);
        if (axis_rc_out != nullptr) *axis_rc_out = axis_rc;
        if (axis_rc != 0) {
            if (g_node_api->removeNodeEventReceiver != nullptr) {
                g_node_api->removeNodeEventReceiver(node, lanlu_axis_node_receiver);
            }
            g_fallback_receiver_added = false;
            g_fallback_node = nullptr;
            return axis_rc;
        }
        g_fallback_axis_registered = true;
    }
    int32_t coast_rc = 0;
    if (!g_fallback_coast_registered) {
        coast_rc = g_node_api->registerNodeEvent(node, NODE_ON_COASTING_AXIS_EVENT, 0, nullptr);
        if (coast_rc == 0) g_fallback_coast_registered = true;
    }
    if (axis_rc_out != nullptr) *axis_rc_out = 0;
    if (coast_rc_out != nullptr) *coast_rc_out = coast_rc;
    return 0;
}

extern "C" __attribute__((visibility("default")))
int lanlu_register_axis_listener(double density) {
    if (density > 0.0) g_axis_density.store(density, std::memory_order_relaxed);
    if (g_axis_registered.load(std::memory_order_acquire) == 1) {
        // 主轴事件已注册；若 coasting 注册失败，下一次刷新继续补注册
        if (g_axis_node != nullptr && !g_axis_coast_registered) {
            int arc = 0, crc = -1;
            axis_register_events_on(g_axis_node, &arc, &crc);
            lanlu_axis_probe_ex(9, 0, arc, crc, (double)g_axis_register_tries.load(),
                1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, g_axis_density.load());
        }
        return 0;
    }
    if (!axis_ensure_node_api()) return -1;
    const int tries = g_axis_register_tries.fetch_add(1, std::memory_order_relaxed) + 1;
    int result = -1;
    int axis_rc = -1, coast_rc = -1;
    if (g_axis_node != nullptr) {
        // overlay 已挂树：补齐/重试事件注册
        result = axis_register_events_on(g_axis_node, &axis_rc, &coast_rc);
    } else {
        const char* ids[2] = {"LGPU_Main", "lanlu_root"};
        for (int i = 0; i < 2; i++) {
            int arc = -1, crc = -1;
            const int rc = lanlu_try_register_node(ids[i], &arc, &crc);
            axis_rc = arc;
            coast_rc = crc;
            if (rc == 0 && arc == 0) {
                result = 0;
                break;
            }
        }
    }
    lanlu_axis_probe_ex(9, result, axis_rc, coast_rc, (double)tries,
        g_axis_node != nullptr ? 1.0 : 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
        g_axis_density.load());
    if (result == 0) {
        g_axis_registered.store(1, std::memory_order_release);
    }
    return result;
}
