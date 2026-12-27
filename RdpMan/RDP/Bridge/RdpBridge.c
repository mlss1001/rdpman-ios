/*
 * RdpBridge.c —— FreeRDP 3.x 自定义客户端的 C 封装（给 Swift 用）。
 *
 * 由 scripts/build-freerdp-ios.sh 编译进 RdpBridge.xcframework（静态库），
 * Swift 侧只在定义了 RDPMAN_USE_FREERDP 时才 import 本模块。
 *
 * 说明：本文件在 Windows 开发机上无法编译验证，API 写法对照 FreeRDP 3.9.0 的
 * client/Sample/tf_freerdp.c 与 include/freerdp/input.h，首次在 Mac 上编译时
 * 可能要做少量字段名/常量名调整（见 docs/verification.md）。
 */

#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "RdpBridge.h"

#include <freerdp/config.h>
#include <freerdp/freerdp.h>
#include <freerdp/constants.h>
#include <freerdp/gdi/gdi.h>
#include <freerdp/input.h>
#include <freerdp/settings.h>
#include <freerdp/client.h>

#include <winpr/crt.h>
#include <winpr/interlocked.h>
#include <winpr/synch.h>
#include <winpr/thread.h>

#if defined(__APPLE__)
/* iOS 目标构建 winpr 时串口(comm)模块与静态通道加载器未编入相应实现，
   这里给出弱桩函数以满足链接；本应用不打开串口，且已关闭声音与剪贴板重定向，
   这些入口在运行时不会被调用到。 */
PVIRTUALCHANNELENTRY freerdp_channels_load_static_addin_entry(LPCSTR pszName,
                                                              LPCSTR pszSubsystem,
                                                              LPCSTR pszType,
                                                              DWORD dwFlags)
{
    return NULL;
}

BOOL CommDeviceIoControl(HANDLE hDevice, DWORD dwIoControlCode, LPVOID lpInBuffer,
                         DWORD nInBufferSize, LPVOID lpOutBuffer, DWORD nOutBufferSize,
                         LPDWORD lpBytesReturned, LPOVERLAPPED lpOverlapped)
{
    return FALSE;
}

int _comm_ioctl_tcsetattr(int fd, int optional_actions, const void* termios_p)
{
    return -1;
}
#endif

typedef struct rdpm_context {
    rdpContext context;
    rdpm_session* owner;
} rdpm_context;

struct rdpm_session {
    RDP_CLIENT_ENTRY_POINTS entry;
    rdpContext* context;
    freerdp* instance;
    rdpm_state_cb on_state;
    rdpm_frame_cb on_frame;
    rdpm_resize_cb on_resize;
    void* user;
    HANDLE thread;
    HANDLE stop_event;
    volatile LONG stop_requested;
    volatile LONG finished;
    volatile LONG last_error;
    volatile LONG logon_type;
    volatile LONG logon_data;
};

static void rdpm_emit(rdpm_session* s, int state, int code)
{
    if (s && s->on_state)
        s->on_state(s->user, state, code);
}

static void rdpm_emit_full_frame(rdpm_session* s, rdpContext* context)
{
    if (!s || !s->on_frame || !context || !context->gdi)
        return;
    rdpGdi* gdi = context->gdi;
    if (!gdi->primary_buffer)
        return;
    s->on_frame(s->user, gdi->primary_buffer, (int)gdi->width, (int)gdi->height, (int)gdi->stride,
                0, 0, (int)gdi->width, (int)gdi->height);
}

static BOOL rdpm_begin_paint(rdpContext* context)
{
    rdpGdi* gdi = context->gdi;
    if (!gdi || !gdi->primary || !gdi->primary->hdc || !gdi->primary->hdc->hwnd)
        return TRUE;
    HGDI_RGN inv = gdi->primary->hdc->hwnd->invalid;
    if (inv)
        inv->null = TRUE;
    return TRUE;
}

static BOOL rdpm_end_paint(rdpContext* context)
{
    rdpm_context* ctx = (rdpm_context*)context;
    rdpm_session* s = ctx->owner;
    rdpGdi* gdi = context->gdi;
    if (!s || !gdi || !gdi->primary_buffer)
        return TRUE;

    int x = 0, y = 0, w = (int)gdi->width, h = (int)gdi->height;
    if (gdi->primary && gdi->primary->hdc && gdi->primary->hdc->hwnd &&
        gdi->primary->hdc->hwnd->invalid) {
        HGDI_RGN inv = gdi->primary->hdc->hwnd->invalid;
        if (inv->null)
            return TRUE;
        x = inv->x;
        y = inv->y;
        w = inv->w;
        h = inv->h;
        inv->null = TRUE;
    }

    if (s->on_frame && w > 0 && h > 0)
        s->on_frame(s->user, gdi->primary_buffer, (int)gdi->width, (int)gdi->height,
                    (int)gdi->stride, x, y, w, h);
    return TRUE;
}

static BOOL rdpm_desktop_resize(rdpContext* context)
{
    rdpm_context* ctx = (rdpm_context*)context;
    rdpm_session* s = ctx->owner;
    rdpSettings* settings = context->settings;
    rdpGdi* gdi = context->gdi;
    UINT32 w = freerdp_settings_get_uint32(settings, FreeRDP_DesktopWidth);
    UINT32 h = freerdp_settings_get_uint32(settings, FreeRDP_DesktopHeight);
    if (!gdi_resize(gdi, w, h))
        return FALSE;
    if (s && s->on_resize)
        s->on_resize(s->user, (int)w, (int)h);
    return TRUE;
}

static BOOL rdpm_pre_connect(freerdp* instance)
{
    rdpSettings* settings = instance->context->settings;
    if (!settings)
        return FALSE;

    freerdp_settings_set_bool(settings, FreeRDP_CertificateCallbackPreferPEM, TRUE);
    freerdp_settings_set_bool(settings, FreeRDP_SupportGraphicsPipeline, FALSE);
    freerdp_settings_set_bool(settings, FreeRDP_AudioPlayback, FALSE);
    freerdp_settings_set_bool(settings, FreeRDP_RedirectClipboard, FALSE);
    return TRUE;
}

static BOOL rdpm_post_connect(freerdp* instance)
{
    rdpContext* context = instance->context;
    rdpm_context* ctx = (rdpm_context*)context;
    rdpm_session* s = ctx->owner;
    rdpSettings* settings = context->settings;

    if (!gdi_init(instance, PIXEL_FORMAT_BGRA32))
        return FALSE;
    freerdp_settings_set_bool(settings, FreeRDP_DeactivateClientDecoding, TRUE);

    context->update->BeginPaint = rdpm_begin_paint;
    context->update->EndPaint = rdpm_end_paint;
    context->update->DesktopResize = rdpm_desktop_resize;

    UINT32 w = freerdp_settings_get_uint32(settings, FreeRDP_DesktopWidth);
    UINT32 h = freerdp_settings_get_uint32(settings, FreeRDP_DesktopHeight);
    if (s) {
        if (s->on_resize)
            s->on_resize(s->user, (int)w, (int)h);
        rdpm_emit(s, RDPM_STATE_CONNECTED, 0);
        rdpm_emit_full_frame(s, context);
    }
    return TRUE;
}

static void rdpm_post_disconnect(freerdp* instance)
{
    if (!instance || !instance->context)
        return;
    gdi_free(instance);
}

static int rdpm_logon_error_info(freerdp* instance, UINT32 data, UINT32 type)
{
    if (!instance || !instance->context)
        return -1;
    rdpm_context* ctx = (rdpm_context*)instance->context;
    if (ctx->owner) {
        InterlockedExchange(&ctx->owner->logon_data, (LONG)data);
        InterlockedExchange(&ctx->owner->logon_type, (LONG)type);
    }
    return 1;
}

static BOOL rdpm_client_new(freerdp* instance, rdpContext* context)
{
    if (!instance || !context)
        return FALSE;
    instance->PreConnect = rdpm_pre_connect;
    instance->PostConnect = rdpm_post_connect;
    instance->PostDisconnect = rdpm_post_disconnect;
    instance->LogonErrorInfo = rdpm_logon_error_info;
    return TRUE;
}

static void rdpm_client_free(freerdp* instance, rdpContext* context)
{
    (void)instance;
    (void)context;
}

static int rdpm_client_start(rdpContext* context)
{
    (void)context;
    return 0;
}

static int rdpm_client_stop(rdpContext* context)
{
    (void)context;
    return 0;
}

static DWORD WINAPI rdpm_thread_proc(LPVOID arg)
{
    rdpm_session* s = (rdpm_session*)arg;
    rdpContext* context = s->context;
    freerdp* instance = s->instance;

    if (!freerdp_connect(instance)) {
        DWORD err = freerdp_get_last_error(context);
        InterlockedExchange(&s->last_error, (LONG)err);
        freerdp_abort_connect_context(context);
        rdpm_emit(s, RDPM_STATE_FAILED, (int)err);
        InterlockedExchange(&s->finished, 1);
        return 0;
    }

    while (!freerdp_shall_disconnect_context(context)) {
        if (InterlockedCompareExchange(&s->stop_requested, 0, 0) != 0)
            break;
        HANDLE handles[64];
        DWORD nCount = freerdp_get_event_handles(context, handles, 64);
        if (nCount == 0)
            break;
        DWORD status = WaitForMultipleObjects(nCount, handles, FALSE, 50);
        if (status == WAIT_FAILED)
            break;
        if (!freerdp_check_event_handles(context)) {
            DWORD err = freerdp_get_last_error(context);
            if (err != FREERDP_ERROR_SUCCESS)
                InterlockedExchange(&s->last_error, (LONG)err);
            break;
        }
    }

    freerdp_disconnect(instance);

    LONG err = InterlockedCompareExchange(&s->last_error, 0, 0);
    LONG stopped = InterlockedCompareExchange(&s->stop_requested, 0, 0);
    if (stopped != 0)
        rdpm_emit(s, RDPM_STATE_DISCONNECTED, 0);
    else if (err != 0)
        rdpm_emit(s, RDPM_STATE_FAILED, (int)err);
    else
        rdpm_emit(s, RDPM_STATE_DISCONNECTED, (int)err);
    InterlockedExchange(&s->finished, 1);
    return 0;
}

static void rdpm_release_context(rdpm_session* s)
{
    if (s->thread) {
        WaitForSingleObject(s->thread, 8000);
        CloseHandle(s->thread);
        s->thread = NULL;
    }
    if (s->context) {
        freerdp_client_stop(s->context);
        freerdp_client_context_free(s->context);
        s->context = NULL;
        s->instance = NULL;
    }
}

rdpm_session* rdpm_session_create(rdpm_state_cb on_state, rdpm_frame_cb on_frame,
                                  rdpm_resize_cb on_resize, void* user)
{
    rdpm_session* s = (rdpm_session*)calloc(1, sizeof(rdpm_session));
    if (!s)
        return NULL;
    s->on_state = on_state;
    s->on_frame = on_frame;
    s->on_resize = on_resize;
    s->user = user;
    s->stop_event = CreateEvent(NULL, TRUE, FALSE, NULL);
    if (!s->stop_event) {
        free(s);
        return NULL;
    }
    return s;
}

void rdpm_session_destroy(rdpm_session* s)
{
    if (!s)
        return;
    rdpm_session_stop(s);
    if (s->stop_event)
        CloseHandle(s->stop_event);
    free(s);
}

int rdpm_session_start(rdpm_session* s, const char* host, int port, const char* username,
                       const char* password, const char* domain, int width, int height,
                       int color_depth, int auto_reconnect, int ignore_certificate)
{
    if (!s || !host || !*host)
        return -1;
    if (s->thread || s->context)
        return -2;
    if (width < 320)
        width = 320;
    if (height < 240)
        height = 240;

    ZeroMemory(&s->entry, sizeof(s->entry));
    s->entry.Version = RDP_CLIENT_INTERFACE_VERSION;
    s->entry.Size = sizeof(RDP_CLIENT_ENTRY_POINTS_V1);
    s->entry.ContextSize = sizeof(rdpm_context);
    s->entry.ClientNew = rdpm_client_new;
    s->entry.ClientFree = rdpm_client_free;
    s->entry.ClientStart = rdpm_client_start;
    s->entry.ClientStop = rdpm_client_stop;

    rdpContext* context = freerdp_client_context_new(&s->entry);
    if (!context)
        return -3;
    rdpm_context* ctx = (rdpm_context*)context;
    ctx->owner = s;
    s->context = context;
    s->instance = context->instance;

    rdpSettings* settings = context->settings;
    freerdp_settings_set_string(settings, FreeRDP_ServerHostname, host);
    freerdp_settings_set_uint32(settings, FreeRDP_ServerPort, (UINT32)(port > 0 ? port : 3389));
    if (username)
        freerdp_settings_set_string(settings, FreeRDP_Username, username);
    if (password)
        freerdp_settings_set_string(settings, FreeRDP_Password, password);
    if (domain && *domain)
        freerdp_settings_set_string(settings, FreeRDP_Domain, domain);
    freerdp_settings_set_uint32(settings, FreeRDP_DesktopWidth, (UINT32)width);
    freerdp_settings_set_uint32(settings, FreeRDP_DesktopHeight, (UINT32)height);
    freerdp_settings_set_uint32(settings, FreeRDP_ColorDepth, (UINT32)(color_depth > 0 ? color_depth : 32));
    freerdp_settings_set_bool(settings, FreeRDP_IgnoreCertificate, ignore_certificate ? TRUE : FALSE);
    freerdp_settings_set_uint32(settings, FreeRDP_AutoReconnectMaxRetries, auto_reconnect ? 20 : 0);

    ResetEvent(s->stop_event);
    InterlockedExchange(&s->stop_requested, 0);
    InterlockedExchange(&s->finished, 0);
    InterlockedExchange(&s->last_error, 0);

    if (freerdp_client_start(context) != 0) {
        freerdp_client_context_free(context);
        s->context = NULL;
        s->instance = NULL;
        return -4;
    }
    s->thread = CreateThread(NULL, 0, rdpm_thread_proc, s, 0, NULL);
    if (!s->thread) {
        freerdp_client_stop(context);
        freerdp_client_context_free(context);
        s->context = NULL;
        s->instance = NULL;
        return -5;
    }
    rdpm_emit(s, RDPM_STATE_CONNECTING, 0);
    return 0;
}

void rdpm_session_stop(rdpm_session* s)
{
    if (!s)
        return;
    InterlockedExchange(&s->stop_requested, 1);
    if (s->stop_event)
        SetEvent(s->stop_event);
    if (s->context)
        freerdp_abort_connect_context(s->context);
    rdpm_release_context(s);
}

static rdpInput* rdpm_input(rdpm_session* s)
{
    if (!s || !s->context || !s->instance)
        return NULL;
    if (InterlockedCompareExchange(&s->finished, 0, 0) != 0)
        return NULL;
    return s->context->input;
}

int rdpm_session_send_key(rdpm_session* s, uint16_t scancode, int extended, int down)
{
    rdpInput* input = rdpm_input(s);
    if (!input)
        return -1;
    UINT16 flags = 0;
    if (extended)
        flags |= KBD_FLAGS_EXTENDED;
    if (!down)
        flags |= KBD_FLAGS_RELEASE;
    return freerdp_input_send_keyboard_event(input, flags, (UINT8)(scancode & 0xFF)) ? 0 : -1;
}

int rdpm_session_send_unicode(rdpm_session* s, uint16_t code, int down)
{
    rdpInput* input = rdpm_input(s);
    if (!input)
        return -1;
    UINT16 flags = down ? 0 : KBD_FLAGS_RELEASE;
    return freerdp_input_send_unicode_keyboard_event(input, flags, code) ? 0 : -1;
}

int rdpm_session_send_mouse_move(rdpm_session* s, int x, int y)
{
    rdpInput* input = rdpm_input(s);
    if (!input)
        return -1;
    return freerdp_input_send_mouse_event(input, PTR_FLAGS_MOVE, (UINT16)x, (UINT16)y) ? 0 : -1;
}

int rdpm_session_send_mouse_button(rdpm_session* s, int x, int y, int button, int down)
{
    rdpInput* input = rdpm_input(s);
    if (!input)
        return -1;
    UINT16 flag;
    switch (button) {
    case RDPM_BUTTON_LEFT:
        flag = PTR_FLAGS_BUTTON1;
        break;
    case RDPM_BUTTON_RIGHT:
        flag = PTR_FLAGS_BUTTON2;
        break;
    default:
        flag = PTR_FLAGS_BUTTON3;
        break;
    }
    UINT16 flags = PTR_FLAGS_MOVE | flag;
    if (down)
        flags |= PTR_FLAGS_DOWN;
    return freerdp_input_send_mouse_event(input, flags, (UINT16)x, (UINT16)y) ? 0 : -1;
}

int rdpm_session_send_mouse_wheel(rdpm_session* s, int x, int y, int delta)
{
    rdpInput* input = rdpm_input(s);
    if (!input)
        return -1;
    if (delta == 0)
        return 0;
    UINT16 flags = PTR_FLAGS_MOVE | PTR_FLAGS_WHEEL;
    int rot = delta;
    if (rot < 0) {
        flags |= PTR_FLAGS_WHEEL_NEGATIVE;
        rot = -rot;
    }
    if (rot > 0x1FF)
        rot = 0x1FF;
    flags |= (UINT16)(rot & WheelRotationMask);
    return freerdp_input_send_mouse_event(input, flags, (UINT16)x, (UINT16)y) ? 0 : -1;
}

int rdpm_session_send_ctrl_alt_del(rdpm_session* s)
{
    rdpInput* input = rdpm_input(s);
    if (!input)
        return -1;
    freerdp_input_send_keyboard_event(input, 0, 0x1D);
    freerdp_input_send_keyboard_event(input, 0, 0x38);
    freerdp_input_send_keyboard_event(input, KBD_FLAGS_EXTENDED, 0x53);
    freerdp_input_send_keyboard_event(input, KBD_FLAGS_EXTENDED | KBD_FLAGS_RELEASE, 0x53);
    freerdp_input_send_keyboard_event(input, KBD_FLAGS_RELEASE, 0x38);
    freerdp_input_send_keyboard_event(input, KBD_FLAGS_RELEASE, 0x1D);
    return 0;
}
