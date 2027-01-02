#import <PostboxShareNotify/PostboxShareNotify.h>
#include <dispatch/dispatch.h>
#include <notify.h>

void PBShareNotifyPost(const char *name) {
    (void)notify_post(name);
}

bool PBShareNotifyRegisterCheck(const char *name, int32_t *token) {
    return notify_register_check(name, token) == NOTIFY_STATUS_OK;
}

bool PBShareNotifyCheck(int32_t token, int32_t *changed) {
    return notify_check(token, changed) == NOTIFY_STATUS_OK;
}

bool PBShareNotifyRegisterMainQueue(const char *name, int32_t *token, void (^handler)(void)) {
    return notify_register_dispatch(name, token, dispatch_get_main_queue(), ^(int unusedToken) {
        (void)unusedToken;
        handler();
    }) == NOTIFY_STATUS_OK;
}

void PBShareNotifyCancel(int32_t token) {
    (void)notify_cancel(token);
}
