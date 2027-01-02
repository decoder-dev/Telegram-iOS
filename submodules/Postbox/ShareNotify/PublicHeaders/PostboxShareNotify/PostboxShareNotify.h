#ifndef POSTBOX_SHARE_NOTIFY_H
#define POSTBOX_SHARE_NOTIFY_H

#include <stdbool.h>
#include <stdint.h>

// Import the public OS notification API through C rather than relying on a
// particular Swift SDK module map exposing <notify.h> transitively.
void PBShareNotifyPost(const char * _Nonnull name);
bool PBShareNotifyRegisterCheck(const char * _Nonnull name, int32_t * _Nonnull token);
bool PBShareNotifyCheck(int32_t token, int32_t * _Nonnull changed);
bool PBShareNotifyRegisterMainQueue(const char * _Nonnull name, int32_t * _Nonnull token, void (^ _Nonnull handler)(void));
void PBShareNotifyCancel(int32_t token);

#endif
