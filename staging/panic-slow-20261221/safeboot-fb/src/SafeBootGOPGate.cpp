// SafeBootGOPGate: publishes IOResources "HPSafeBootGOP" only in safe boot (-x).
// UEFIGraphicsFB's personality (staged copy) gets IOResourceMatch=HPSafeBootGOP,
// so the GOP framebuffer exists in safe mode (Aux KC / XeGfxDisplay skipped)
// and never competes with XeGfxDisplay in a normal boot.
#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <pexpert/pexpert.h>

class SafeBootGOPGate : public IOService {
    OSDeclareDefaultStructors(SafeBootGOPGate)
public:
    IOService *probe(IOService *provider, SInt32 *score) override;
    bool start(IOService *provider) override;
};

OSDefineMetaClassAndStructors(SafeBootGOPGate, IOService)

static bool isSafeBoot() {
    char buf[8];
    return PE_parse_boot_argn("-x", buf, sizeof(buf));
}

IOService *SafeBootGOPGate::probe(IOService *provider, SInt32 *score) {
    if (!isSafeBoot()) return nullptr;   // normal boot: do nothing, stay unloaded
    return IOService::probe(provider, score);
}

bool SafeBootGOPGate::start(IOService *provider) {
    if (!IOService::start(provider)) return false;
    setProperty("SafeBoot", kOSBooleanTrue);
    publishResource("HPSafeBootGOP", kOSBooleanTrue);
    IOLog("SafeBootGOPGate: safe boot, published HPSafeBootGOP for UEFIGraphicsFB\n");
    registerService();
    return true;
}
