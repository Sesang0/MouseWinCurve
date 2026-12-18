#ifndef MWC_BRIDGE_H
#define MWC_BRIDGE_H
#include <stdbool.h>
#include <ApplicationServices/ApplicationServices.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
/// 커서 워프 뒤 약 0.25초 동안 실제 입력이 억제되는 것을 막습니다. Swift에서는 직접 부를 수 없습니다.
static inline bool mwc_disable_warp_suppression(void) {
    return CGSetLocalEventsSuppressionInterval(0) == kCGErrorSuccess;
}
#pragma clang diagnostic pop

#endif
