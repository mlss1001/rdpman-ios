#ifndef RDPMAN_RDPBRIDGE_H
#define RDPMAN_RDPBRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct rdpm_session rdpm_session;

enum {
    RDPM_STATE_CONNECTING = 0,
    RDPM_STATE_CONNECTED = 1,
    RDPM_STATE_DISCONNECTED = 2,
    RDPM_STATE_FAILED = 3,
    RDPM_STATE_RECONNECTING = 4
};

enum {
    RDPM_BUTTON_LEFT = 1,
    RDPM_BUTTON_RIGHT = 2,
    RDPM_BUTTON_MIDDLE = 3
};

typedef void (*rdpm_state_cb)(void* user, int state, int code);
/* pixels: 整帧 BGRA（每像素 4 字节，行步长 stride）；(x, y, w, h) 为本次脏区域。
   指针只在回调期间有效，Swift 侧必须立刻拷贝。 */
typedef void (*rdpm_frame_cb)(void* user, const uint8_t* pixels, int width, int height,
                              int stride, int x, int y, int w, int h);
typedef void (*rdpm_resize_cb)(void* user, int width, int height);

rdpm_session* rdpm_session_create(rdpm_state_cb on_state, rdpm_frame_cb on_frame,
                                  rdpm_resize_cb on_resize, void* user);
void rdpm_session_destroy(rdpm_session* session);

/* 返回 0 成功；负数为本地错误（-1 参数错误，-2 已在运行，-3 上下文创建失败，
   -4 客户端启动失败，-5 线程创建失败）。连接结果通过 on_state 回调返回。 */
int rdpm_session_start(rdpm_session* session, const char* host, int port, const char* username,
                       const char* password, const char* domain, int width, int height,
                       int color_depth, int auto_reconnect, int ignore_certificate);
void rdpm_session_stop(rdpm_session* session);

/* 以下输入函数在会话未连接时返回 -1，成功返回 0。scancode 为 PS/2 set 1 低 8 位，
   extended 表示带 0xE0 前缀的扩展键。 */
int rdpm_session_send_key(rdpm_session* session, uint16_t scancode, int extended, int down);
int rdpm_session_send_unicode(rdpm_session* session, uint16_t code, int down);
int rdpm_session_send_mouse_move(rdpm_session* session, int x, int y);
int rdpm_session_send_mouse_button(rdpm_session* session, int x, int y, int button, int down);
int rdpm_session_send_mouse_wheel(rdpm_session* session, int x, int y, int delta);
int rdpm_session_send_ctrl_alt_del(rdpm_session* session);

#ifdef __cplusplus
}
#endif

#endif
