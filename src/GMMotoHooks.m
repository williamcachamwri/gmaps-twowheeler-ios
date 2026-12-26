/*
 * GMMotoHooks.m
 *
 * Google Maps iOS (26.38.1) Vietnam Two-Wheeler (Motorcycle) Compatibility Patch
 * for carrier-locked iPhones (iPhone Lock / SIM interposer / ICCID / TMSI / QPE).
 *
 * Compiled with -fno-objc-arc so raw IMP swizzling preserves exact Objective-C
 * retain/release ownership (including init... and copy methods) with zero ARC
 * interference.
 */

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Security/Security.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <stdatomic.h>
#import <string.h>

#import "GMMotoPolicy.h"
#import "GMLiquidGlassUI.h"

static os_log_t gMotoLog = NULL;
static const void *const kGMMotoForcedTrueFlagKey = &kGMMotoForcedTrueFlagKey;
static atomic_bool gMotoNeedsClientParamsRefetch = false;
static atomic_bool gMotoDidTriggerRefetch = false;
static atomic_int gMotoInstalledHooks = 0;

static NSString *const kGMCountryUpper = @"VN";
static NSString *const kGMCountryLower = @"vn";
static NSString *const kGMMCCString = @"452";
static NSString *const kGMMNCString = @"04";
static NSString *const kGMCarrierName = @"Viettel";
static NSString *const kGMLegalCountryDefaultsKey = @"kGMSMapsUserClientLegalCountry";

/* -------------------------------------------------------------------------- */
/* Safe Swizzling Utilities (Strict Type Encoding Verification)               */
/* -------------------------------------------------------------------------- */

static BOOL GMTypeEncodingMatches(const char *actual, const char *expected) {
    if (actual == NULL || expected == NULL) {
        return NO;
    }
    return strcmp(actual, expected) == 0;
}

static BOOL GMReplaceInstanceMethod(Class cls,
                                    SEL sel,
                                    const char *expectedTypes,
                                    IMP newIMP,
                                    IMP *outOrigIMP) {
    if (cls == Nil || sel == NULL || newIMP == NULL || outOrigIMP == NULL) {
        return NO;
    }
    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) {
        return NO;
    }
    const char *actualTypes = method_getTypeEncoding(m);
    if (expectedTypes != NULL && !GMTypeEncodingMatches(actualTypes, expectedTypes)) {
        os_log_error(gMotoLog,
                     "Skip -[%s %s]: type mismatch actual=%s expected=%s",
                     class_getName(cls), sel_getName(sel),
                     actualTypes ? actualTypes : "(null)", expectedTypes);
        return NO;
    }
    IMP existingIMP = method_getImplementation(m);
    if (existingIMP == NULL || existingIMP == newIMP) {
        return NO;
    }
    *outOrigIMP = existingIMP;
    if (!class_addMethod(cls, sel, newIMP, actualTypes)) {
        *outOrigIMP = method_setImplementation(m, newIMP);
    }
    atomic_fetch_add(&gMotoInstalledHooks, 1);
    return YES;
}

static BOOL GMReplaceClassMethod(Class cls,
                                 SEL sel,
                                 const char *expectedTypes,
                                 IMP newIMP,
                                 IMP *outOrigIMP) {
    if (cls == Nil) {
        return NO;
    }
    Class meta = object_getClass((id)cls);
    if (meta == Nil) {
        return NO;
    }
    return GMReplaceInstanceMethod(meta, sel, expectedTypes, newIMP, outOrigIMP);
}

/* -------------------------------------------------------------------------- */
/* Typed GPBMessage Dynamic Property Helpers                                  */
/* -------------------------------------------------------------------------- */

static BOOL GMGetBoolProp(id obj, SEL getter) {
    if (obj == nil || ![obj respondsToSelector:getter]) {
        return NO;
    }
    return ((BOOL (*)(id, SEL))objc_msgSend)(obj, getter);
}

static void GMSetBoolProp(id obj, SEL setter, BOOL val) {
    if (obj == nil || ![obj respondsToSelector:setter]) {
        return;
    }
    ((void (*)(id, SEL, BOOL))objc_msgSend)(obj, setter, val);
}

static int32_t GMGetInt32Prop(id obj, SEL getter) {
    if (obj == nil || ![obj respondsToSelector:getter]) {
        return 0;
    }
    return ((int32_t (*)(id, SEL))objc_msgSend)(obj, getter);
}

static void GMSetInt32Prop(id obj, SEL setter, int32_t val) {
    if (obj == nil || ![obj respondsToSelector:setter]) {
        return;
    }
    ((void (*)(id, SEL, int32_t))objc_msgSend)(obj, setter, val);
}

static id GMGetObjProp(id obj, SEL getter) {
    if (obj == nil || ![obj respondsToSelector:getter]) {
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)(obj, getter);
}

static void GMSetObjProp(id obj, SEL setter, id val) {
    if (obj == nil || ![obj respondsToSelector:setter]) {
        return;
    }
    ((void (*)(id, SEL, id))objc_msgSend)(obj, setter, val);
}

static const char *GMUTF8OrNull(id maybeString) {
    if (maybeString == nil || ![maybeString isKindOfClass:[NSString class]]) {
        return NULL;
    }
    return [(NSString *)maybeString UTF8String];
}

/* -------------------------------------------------------------------------- */
/* Protobuf Mutation Helpers (Verified against maps 26.38.1 GPB classes)      */
/* -------------------------------------------------------------------------- */

static id GMBuildVietnamMccMnc(NSString *existingMcc, NSString *existingMnc) {
    Class mccMncCls = objc_getClass("GMMCICarrierInfo_MccMnc");
    if (mccMncCls == Nil) {
        return nil;
    }
    id mccMnc = [[[mccMncCls alloc] init] autorelease];
    const char *cMcc = GMUTF8OrNull(existingMcc);
    const char *cMnc = GMUTF8OrNull(existingMnc);
    NSString *finalMcc = gm_moto_should_override_mcc(cMcc) ? kGMMCCString : existingMcc;
    NSString *finalMnc = gm_moto_should_override_mnc(cMcc, cMnc) ? kGMMNCString : existingMnc;
    GMSetObjProp(mccMnc, @selector(setMcc:), finalMcc);
    GMSetObjProp(mccMnc, @selector(setMnc:), finalMnc);
    return mccMnc;
}

static BOOL GMCarrierInfoNeedsPatch(id carrierInfo) {
    if (carrierInfo == nil) {
        return YES;
    }
    if (!GMGetBoolProp(carrierInfo, @selector(hasMccMnc))) {
        return YES;
    }
    id mccMnc = GMGetObjProp(carrierInfo, @selector(mccMnc));
    if (mccMnc == nil) {
        return YES;
    }
    const char *mcc = GMUTF8OrNull(GMGetObjProp(mccMnc, @selector(mcc)));
    const char *mnc = GMUTF8OrNull(GMGetObjProp(mccMnc, @selector(mnc)));
    return gm_moto_should_override_mcc(mcc) || gm_moto_should_override_mnc(mcc, mnc);
}

static void GMPatchCarrierInfoOnProto(id proto) {
    if (proto == nil || ![proto respondsToSelector:@selector(setSimCarrierInfo:)]) {
        return;
    }
    id existingCarrier = GMGetBoolProp(proto, @selector(hasSimCarrierInfo))
                             ? GMGetObjProp(proto, @selector(simCarrierInfo))
                             : nil;
    if (!GMCarrierInfoNeedsPatch(existingCarrier)) {
        return;
    }
    Class carrierCls = objc_getClass("GMMCICarrierInfo");
    if (carrierCls == Nil) {
        return;
    }
    NSString *origMcc = nil;
    NSString *origMnc = nil;
    if (existingCarrier != nil && GMGetBoolProp(existingCarrier, @selector(hasMccMnc))) {
        id mm = GMGetObjProp(existingCarrier, @selector(mccMnc));
        origMcc = GMGetObjProp(mm, @selector(mcc));
        origMnc = GMGetObjProp(mm, @selector(mnc));
    }
    id newCarrier = [[[carrierCls alloc] init] autorelease];
    id newMccMnc = GMBuildVietnamMccMnc(origMcc, origMnc);
    if (newMccMnc != nil) {
        GMSetObjProp(newCarrier, @selector(setMccMnc:), newMccMnc);
        GMSetObjProp(proto, @selector(setSimCarrierInfo:), newCarrier);
    }
}

static void GMPatchClientPropertiesRequest(id proto) {
    if (proto == nil) {
        return;
    }
    const char *legal = GMUTF8OrNull(GMGetBoolProp(proto, @selector(hasLegalCountry))
                                         ? GMGetObjProp(proto, @selector(legalCountry))
                                         : nil);
    if (gm_moto_should_override_country(legal)) {
        GMSetObjProp(proto, @selector(setLegalCountry:), kGMCountryUpper);
    }

    const char *devLegal = GMUTF8OrNull(GMGetBoolProp(proto, @selector(hasDeviceLegalCountry))
                                            ? GMGetObjProp(proto, @selector(deviceLegalCountry))
                                            : nil);
    if (gm_moto_should_override_country(devLegal)) {
        GMSetObjProp(proto, @selector(setDeviceLegalCountry:), kGMCountryUpper);
    }

    const char *simCountry = GMUTF8OrNull(GMGetBoolProp(proto, @selector(hasSimCountryCode))
                                              ? GMGetObjProp(proto, @selector(simCountryCode))
                                              : nil);
    if (gm_moto_should_override_country(simCountry)) {
        GMSetObjProp(proto, @selector(setSimCountryCode:), kGMCountryUpper);
    }

    BOOL hasMcc = GMGetBoolProp(proto, @selector(hasMobileCountryCode));
    int32_t mccVal = hasMcc ? GMGetInt32Prop(proto, @selector(mobileCountryCode)) : 0;
    if (!hasMcc || mccVal != kGMMotoTargetMCCInt) {
        GMSetInt32Prop(proto, @selector(setMobileCountryCode:), kGMMotoTargetMCCInt);
    }

    GMPatchCarrierInfoOnProto(proto);
}

static BOOL GMClientInformationNeedsPatch(id info) {
    if (info == nil) {
        return NO;
    }
    const char *legal = GMUTF8OrNull(GMGetBoolProp(info, @selector(hasLegalCountry))
                                         ? GMGetObjProp(info, @selector(legalCountry))
                                         : nil);
    if (gm_moto_should_override_country(legal)) {
        return YES;
    }
    const char *simCountry = GMUTF8OrNull(GMGetBoolProp(info, @selector(hasSimCountryCode))
                                              ? GMGetObjProp(info, @selector(simCountryCode))
                                              : nil);
    if (gm_moto_should_override_country(simCountry)) {
        return YES;
    }
    id carrierInfo = GMGetBoolProp(info, @selector(hasSimCarrierInfo))
                         ? GMGetObjProp(info, @selector(simCarrierInfo))
                         : nil;
    return GMCarrierInfoNeedsPatch(carrierInfo);
}

static void GMPatchClientInformationInPlace(id info) {
    if (info == nil) {
        return;
    }
    const char *legal = GMUTF8OrNull(GMGetBoolProp(info, @selector(hasLegalCountry))
                                         ? GMGetObjProp(info, @selector(legalCountry))
                                         : nil);
    if (gm_moto_should_override_country(legal)) {
        GMSetObjProp(info, @selector(setLegalCountry:), kGMCountryUpper);
    }
    const char *simCountry = GMUTF8OrNull(GMGetBoolProp(info, @selector(hasSimCountryCode))
                                              ? GMGetObjProp(info, @selector(simCountryCode))
                                              : nil);
    if (gm_moto_should_override_country(simCountry)) {
        GMSetObjProp(info, @selector(setSimCountryCode:), kGMCountryUpper);
    }
    GMPatchCarrierInfoOnProto(info);
}

static BOOL GMTwoWheelerProtoIsEnabled(id tw) {
    if (tw == nil) {
        return NO;
    }
    return GMGetBoolProp(tw, @selector(showTwoWheelerMode)) &&
           GMGetBoolProp(tw, @selector(stickyEnableTwoWheelerMode)) &&
           GMGetBoolProp(tw, @selector(enableTwoWheelerEnroute)) &&
           GMGetBoolProp(tw, @selector(enableTwoWheelerCommute)) &&
           GMGetBoolProp(tw, @selector(enableModePromos));
}

static void GMPatchTwoWheelerProtoInPlace(id tw) {
    if (tw == nil) {
        return;
    }
    GMSetBoolProp(tw, @selector(setShowTwoWheelerMode:), YES);
    GMSetBoolProp(tw, @selector(setStickyEnableTwoWheelerMode:), YES);
    GMSetBoolProp(tw, @selector(setEnableTwoWheelerEnroute:), YES);
    GMSetBoolProp(tw, @selector(setEnableTwoWheelerCommute:), YES);
    GMSetBoolProp(tw, @selector(setEnableModePromos:), YES);
}

static BOOL GMEnableFeaturesProtoHasTwoWheeler(id ef) {
    if (ef == nil) {
        return NO;
    }
    return GMGetBoolProp(ef, @selector(twoWheelerFeatures));
}

static void GMPatchEnableFeaturesProtoInPlace(id ef) {
    if (ef == nil) {
        return;
    }
    GMSetBoolProp(ef, @selector(setTwoWheelerFeatures:), YES);
}

static void GMPatchParameterGroupProto(id group) {
    if (group == nil) {
        return;
    }
    Class pgCls = objc_getClass("GMMParameterGroupProto");
    if (pgCls == Nil || ![group isKindOfClass:pgCls]) {
        return;
    }
    if (GMGetBoolProp(group, @selector(hasTwoWheeler))) {
        id tw = GMGetObjProp(group, @selector(twoWheeler));
        GMPatchTwoWheelerProtoInPlace(tw);
    }
    if (GMGetBoolProp(group, @selector(hasEnableFeatures))) {
        id ef = GMGetObjProp(group, @selector(enableFeatures));
        GMPatchEnableFeaturesProtoInPlace(ef);
    }
}

static void GMPatchClientParametersContainer(id container) {
    if (container == nil) {
        return;
    }
    Class pgCls = objc_getClass("GMMParameterGroupProto");
    Class respCls = objc_getClass("GMMClientParametersResponseProto");
    if (pgCls != Nil && [container isKindOfClass:pgCls]) {
        GMPatchParameterGroupProto(container);
        return;
    }
    if (respCls != Nil && [container isKindOfClass:respCls]) {
        id arr = GMGetObjProp(container, @selector(parameterGroupArray));
        if ([arr isKindOfClass:[NSArray class]]) {
            for (id g in (NSArray *)arr) {
                GMPatchParameterGroupProto(g);
            }
        }
        return;
    }
    if ([container isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)container) {
            GMPatchParameterGroupProto(item);
        }
    } else if ([container isKindOfClass:[NSDictionary class]]) {
        for (id val in [(NSDictionary *)container allValues]) {
            GMPatchParameterGroupProto(val);
        }
    }
}

static void GMPatchTravelModeOptions(id tmo) {
    if (tmo == nil) {
        return;
    }
    if (!GMGetBoolProp(tmo, @selector(enableTwoWheeler))) {
        GMSetBoolProp(tmo, @selector(setEnableTwoWheeler:), YES);
    }
}

static void GMPatchDirectionsOptions(id opts, BOOL createTmoIfMissing) {
    if (opts == nil) {
        return;
    }
    if (![opts respondsToSelector:@selector(travelModeOptions)]) {
        return;
    }
    BOOL hasTmo = GMGetBoolProp(opts, @selector(hasTravelModeOptions));
    id tmo = hasTmo ? GMGetObjProp(opts, @selector(travelModeOptions)) : nil;
    if (tmo == nil && createTmoIfMissing) {
        Class tmoCls = objc_getClass("GMTTDTravelModeOptions");
        if (tmoCls != Nil && [opts respondsToSelector:@selector(setTravelModeOptions:)]) {
            tmo = [[[tmoCls alloc] init] autorelease];
            GMSetObjProp(opts, @selector(setTravelModeOptions:), tmo);
        }
    }
    GMPatchTravelModeOptions(tmo);
}

static void GMPatchDirectionsRequestAny(id obj, BOOL createTmoIfMissing) {
    if (obj == nil) {
        return;
    }
    Class tactileReqCls = objc_getClass("GMMDTactileDirectionsRequestProto");
    Class gmmReqCls = objc_getClass("GMMDDirectionsRequest");
    Class gmttReqCls = objc_getClass("GMTTDirectionsRequest");
    Class gmmOptsCls = objc_getClass("GMMDOptions");
    Class gmttOptsCls = objc_getClass("GMTTDOptions");
    Class tmoCls = objc_getClass("GMTTDTravelModeOptions");

    if (tactileReqCls != Nil && [obj isKindOfClass:tactileReqCls]) {
        if (GMGetBoolProp(obj, @selector(hasRequest))) {
            id inner = GMGetObjProp(obj, @selector(request));
            GMPatchDirectionsRequestAny(inner, createTmoIfMissing);
        }
        return;
    }
    if ((gmmReqCls != Nil && [obj isKindOfClass:gmmReqCls]) ||
        (gmttReqCls != Nil && [obj isKindOfClass:gmttReqCls])) {
        if (GMGetBoolProp(obj, @selector(hasOptions))) {
            id opts = GMGetObjProp(obj, @selector(options));
            GMPatchDirectionsOptions(opts, createTmoIfMissing);
        }
        return;
    }
    if ((gmmOptsCls != Nil && [obj isKindOfClass:gmmOptsCls]) ||
        (gmttOptsCls != Nil && [obj isKindOfClass:gmttOptsCls])) {
        GMPatchDirectionsOptions(obj, createTmoIfMissing);
        return;
    }
    if (tmoCls != Nil && [obj isKindOfClass:tmoCls]) {
        GMPatchTravelModeOptions(obj);
    }
}

static void GMMarkFlagForcedTrue(id flag) {
    if (flag == nil) {
        return;
    }
    objc_setAssociatedObject(flag, kGMMotoForcedTrueFlagKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if ([flag respondsToSelector:@selector(setFlagValueInternal:override:)]) {
        ((void (*)(id, SEL, id, BOOL))objc_msgSend)(
            flag, @selector(setFlagValueInternal:override:), @YES, YES);
    }
}

/* -------------------------------------------------------------------------- */
/* Layer 1: CoreTelephony, GMSCellularInfo, ULRCarrier                        */
/* -------------------------------------------------------------------------- */

static NSString *(*orig_CTCarrier_isoCountryCode)(id, SEL) = NULL;
static NSString *(*orig_CTCarrier_mobileCountryCode)(id, SEL) = NULL;
static NSString *(*orig_CTCarrier_mobileNetworkCode)(id, SEL) = NULL;
static NSString *(*orig_CTCarrier_carrierName)(id, SEL) = NULL;

static NSString *hook_CTCarrier_isoCountryCode(id self, SEL _cmd) {
    NSString *orig = orig_CTCarrier_isoCountryCode ? orig_CTCarrier_isoCountryCode(self, _cmd) : nil;
    if (gm_moto_should_override_country(GMUTF8OrNull(orig))) {
        return kGMCountryLower;
    }
    return orig;
}

static NSString *hook_CTCarrier_mobileCountryCode(id self, SEL _cmd) {
    NSString *orig = orig_CTCarrier_mobileCountryCode ? orig_CTCarrier_mobileCountryCode(self, _cmd) : nil;
    if (gm_moto_should_override_mcc(GMUTF8OrNull(orig))) {
        return kGMMCCString;
    }
    return orig;
}

static NSString *hook_CTCarrier_mobileNetworkCode(id self, SEL _cmd) {
    NSString *origMcc = orig_CTCarrier_mobileCountryCode
                            ? orig_CTCarrier_mobileCountryCode(self, @selector(mobileCountryCode))
                            : nil;
    NSString *origMnc = orig_CTCarrier_mobileNetworkCode ? orig_CTCarrier_mobileNetworkCode(self, _cmd) : nil;
    if (gm_moto_should_override_mnc(GMUTF8OrNull(origMcc), GMUTF8OrNull(origMnc))) {
        return kGMMNCString;
    }
    return origMnc;
}

static NSString *hook_CTCarrier_carrierName(id self, SEL _cmd) {
    NSString *origMcc = orig_CTCarrier_mobileCountryCode
                            ? orig_CTCarrier_mobileCountryCode(self, @selector(mobileCountryCode))
                            : nil;
    NSString *origName = orig_CTCarrier_carrierName ? orig_CTCarrier_carrierName(self, _cmd) : nil;
    if (gm_moto_should_override_mcc(GMUTF8OrNull(origMcc)) ||
        origName == nil ||
        [origName isEqualToString:@"--"] ||
        [origName length] == 0) {
        return kGMCarrierName;
    }
    return origName;
}

static NSString *(*orig_GMSCellularInfo_SIMCountryCode)(id, SEL) = NULL;
static id (*orig_GMSCellularInfo_mobileCarrierInfo)(id, SEL) = NULL;

static NSString *hook_GMSCellularInfo_SIMCountryCode(id self, SEL _cmd) {
    NSString *orig = orig_GMSCellularInfo_SIMCountryCode ? orig_GMSCellularInfo_SIMCountryCode(self, _cmd) : nil;
    const char *cOrig = GMUTF8OrNull(orig);
    if (gm_moto_should_override_country(cOrig)) {
        return gm_moto_prefers_uppercase_country(cOrig) ? kGMCountryUpper : kGMCountryLower;
    }
    return orig;
}

static id hook_GMSCellularInfo_mobileCarrierInfo(id self, SEL _cmd) {
    id orig = orig_GMSCellularInfo_mobileCarrierInfo ? orig_GMSCellularInfo_mobileCarrierInfo(self, _cmd) : nil;
    NSString *mcc = (orig != nil) ? GMGetObjProp(orig, @selector(mcc)) : nil;
    NSString *mnc = (orig != nil) ? GMGetObjProp(orig, @selector(mnc)) : nil;
    const char *cMcc = GMUTF8OrNull(mcc);
    const char *cMnc = GMUTF8OrNull(mnc);
    if (orig != nil && !gm_moto_should_override_mcc(cMcc) && !gm_moto_should_override_mnc(cMcc, cMnc)) {
        return orig;
    }
    id rebuilt = GMBuildVietnamMccMnc(mcc, mnc);
    return rebuilt != nil ? rebuilt : orig;
}

static NSString *(*orig_ULRCarrier_isoCountryCode)(id, SEL) = NULL;
static NSString *(*orig_ULRCarrier_mobileCountryCode)(id, SEL) = NULL;
static NSString *(*orig_ULRCarrier_mobileNetworkCode)(id, SEL) = NULL;

static NSString *hook_ULRCarrier_isoCountryCode(id self, SEL _cmd) {
    NSString *orig = orig_ULRCarrier_isoCountryCode ? orig_ULRCarrier_isoCountryCode(self, _cmd) : nil;
    const char *cOrig = GMUTF8OrNull(orig);
    if (gm_moto_should_override_country(cOrig)) {
        return gm_moto_prefers_uppercase_country(cOrig) ? kGMCountryUpper : kGMCountryLower;
    }
    return orig;
}

static NSString *hook_ULRCarrier_mobileCountryCode(id self, SEL _cmd) {
    NSString *orig = orig_ULRCarrier_mobileCountryCode ? orig_ULRCarrier_mobileCountryCode(self, _cmd) : nil;
    if (gm_moto_should_override_mcc(GMUTF8OrNull(orig))) {
        return kGMMCCString;
    }
    return orig;
}

static NSString *hook_ULRCarrier_mobileNetworkCode(id self, SEL _cmd) {
    NSString *origMcc = orig_ULRCarrier_mobileCountryCode
                            ? orig_ULRCarrier_mobileCountryCode(self, @selector(mobileCountryCode))
                            : nil;
    NSString *origMnc = orig_ULRCarrier_mobileNetworkCode ? orig_ULRCarrier_mobileNetworkCode(self, _cmd) : nil;
    if (gm_moto_should_override_mnc(GMUTF8OrNull(origMcc), GMUTF8OrNull(origMnc))) {
        return kGMMNCString;
    }
    return origMnc;
}

/* -------------------------------------------------------------------------- */
/* Layer 2: Legal Country, ClientProperties (DASH), ClientInformation (gRPC)  */
/* -------------------------------------------------------------------------- */

static void GMNormalizeLegalCountryDefaults(NSUserDefaults *defaults) {
    if (defaults == nil) {
        return;
    }
    id stored = [defaults objectForKey:kGMLegalCountryDefaultsKey];
    const char *cStored = GMUTF8OrNull(stored);
    if (gm_moto_should_override_country(cStored)) {
        if (stored != nil) {
            atomic_store(&gMotoNeedsClientParamsRefetch, true);
        }
        [defaults setObject:kGMCountryUpper forKey:kGMLegalCountryDefaultsKey];
    }
}

static id (*orig_GMSDASHClientState_initWithDefaults)(id, SEL, id) = NULL;
static NSString *(*orig_GMSDASHClientState_legalCountry)(id, SEL) = NULL;
static void (*orig_GMSDASHClientState_updateClientInfo)(id, SEL, id) = NULL;
static void (*orig_GMSDASHClientState_updateResp2)(id, SEL, id, BOOL) = NULL;
static void (*orig_GMSDASHClientState_updateResp3)(id, SEL, id, BOOL, BOOL) = NULL;

static id hook_GMSDASHClientState_initWithDefaults(id self, SEL _cmd, id defaults) {
    if ([defaults isKindOfClass:[NSUserDefaults class]]) {
        GMNormalizeLegalCountryDefaults((NSUserDefaults *)defaults);
    }
    return orig_GMSDASHClientState_initWithDefaults(self, _cmd, defaults);
}

static NSString *hook_GMSDASHClientState_legalCountry(id self, SEL _cmd) {
    NSString *orig = orig_GMSDASHClientState_legalCountry(self, _cmd);
    if (gm_moto_should_override_country(GMUTF8OrNull(orig))) {
        return kGMCountryUpper;
    }
    return orig;
}

static void hook_GMSDASHClientState_updateClientInfo(id self, SEL _cmd, id info) {
    orig_GMSDASHClientState_updateClientInfo(self, _cmd, info);
    GMPatchClientInformationInPlace(info);
}

static id GMNormalizedClientPropertiesResponse(id resp) {
    if (resp == nil || !GMGetBoolProp(resp, @selector(hasNewLegalCountry))) {
        return resp;
    }
    NSString *newLC = GMGetObjProp(resp, @selector(newLegalCountry));
    if (!gm_moto_should_override_country(GMUTF8OrNull(newLC))) {
        return resp;
    }
    id copy = [[resp copy] autorelease];
    if (copy != nil) {
        GMSetObjProp(copy, @selector(setNewLegalCountry:), kGMCountryUpper);
        return copy;
    }
    return resp;
}

static void hook_GMSDASHClientState_updateResp2(id self, SEL _cmd, id resp, BOOL skipUserState) {
    id patched = GMNormalizedClientPropertiesResponse(resp);
    orig_GMSDASHClientState_updateResp2(self, _cmd, patched, skipUserState);
}

static void hook_GMSDASHClientState_updateResp3(id self, SEL _cmd, id resp, BOOL skipUserState, BOOL skipZwieback) {
    id patched = GMNormalizedClientPropertiesResponse(resp);
    orig_GMSDASHClientState_updateResp3(self, _cmd, patched, skipUserState, skipZwieback);
}

static id (*orig_GMSDASHConnection_clientProps)(id, SEL, BOOL, BOOL, BOOL, id) = NULL;
static NSString *(*orig_GMSDASHConnection_legalCountry)(id, SEL) = NULL;

static id hook_GMSDASHConnection_clientProps(id self, SEL _cmd,
                                             BOOL suppressUserState,
                                             BOOL requireAdSpam,
                                             BOOL requirePhenotype,
                                             id ctx) {
    id proto = orig_GMSDASHConnection_clientProps(
        self, _cmd, suppressUserState, requireAdSpam, requirePhenotype, ctx);
    GMPatchClientPropertiesRequest(proto);
    return proto;
}

static NSString *hook_GMSDASHConnection_legalCountry(id self, SEL _cmd) {
    NSString *orig = orig_GMSDASHConnection_legalCountry(self, _cmd);
    if (gm_moto_should_override_country(GMUTF8OrNull(orig))) {
        return kGMCountryUpper;
    }
    return orig;
}

static id (*orig_GMSHybridFetcher_clientInformation)(id, SEL) = NULL;
static id (*orig_GMSGMMClientHTTPHeaderAttachment_clientInformation)(id, SEL) = NULL;
static NSString *(*orig_GMSLocalizationProvider_legalCountry)(id, SEL) = NULL;
static NSString *(*orig_GMSHybridGRPCService_legalCountry)(id, SEL) = NULL;
static NSString *(*orig_SMCTileFetcher_currentLegalCountry)(id, SEL) = NULL;

static id hook_GMSHybridFetcher_clientInformation(id self, SEL _cmd) {
    id info = orig_GMSHybridFetcher_clientInformation(self, _cmd);
    if (info != nil && GMClientInformationNeedsPatch(info)) {
        id copy = [[info copy] autorelease];
        if (copy != nil) {
            GMPatchClientInformationInPlace(copy);
            return copy;
        }
        GMPatchClientInformationInPlace(info);
    }
    return info;
}

static id hook_GMSGMMClientHTTPHeaderAttachment_clientInformation(id self, SEL _cmd) {
    id info = orig_GMSGMMClientHTTPHeaderAttachment_clientInformation(self, _cmd);
    if (info != nil && GMClientInformationNeedsPatch(info)) {
        id copy = [[info copy] autorelease];
        if (copy != nil) {
            GMPatchClientInformationInPlace(copy);
            return copy;
        }
        GMPatchClientInformationInPlace(info);
    }
    return info;
}

static NSString *hook_GMSLocalizationProvider_legalCountry(id self, SEL _cmd) {
    NSString *orig = orig_GMSLocalizationProvider_legalCountry(self, _cmd);
    if (gm_moto_should_override_country(GMUTF8OrNull(orig))) {
        return kGMCountryUpper;
    }
    return orig;
}

static NSString *hook_GMSHybridGRPCService_legalCountry(id self, SEL _cmd) {
    NSString *orig = orig_GMSHybridGRPCService_legalCountry(self, _cmd);
    if (gm_moto_should_override_country(GMUTF8OrNull(orig))) {
        return kGMCountryUpper;
    }
    return orig;
}

static NSString *hook_SMCTileFetcher_currentLegalCountry(id self, SEL _cmd) {
    NSString *orig = orig_SMCTileFetcher_currentLegalCountry(self, _cmd);
    if (gm_moto_should_override_country(GMUTF8OrNull(orig))) {
        return kGMCountryUpper;
    }
    return orig;
}

/* -------------------------------------------------------------------------- */
/* Layer 3: ClientParameters, TwoWheelerParameters, EnableFeatures, Flags     */
/* -------------------------------------------------------------------------- */

static BOOL (*orig_GMSClientParameters_updateParamGroup)(id, SEL, id) = NULL;
static BOOL (*orig_GMSClientParameters_updateTypedParamGroup)(id, SEL, id) = NULL;
static void (*orig_GMSClientParameters_handleResp)(id, SEL, id) = NULL;
static id (*orig_GMSClientParameters_reloadSaved)(id, SEL) = NULL;
static void (*orig_GMSClientParameters_paramsDidFinishUpdating)(id, SEL) = NULL;

static BOOL (*orig_AZAppClientParameters_updateTypedParamGroup)(id, SEL, id) = NULL;
static void (*orig_AZAppClientParameters_handleResp)(id, SEL, id) = NULL;
static BOOL (*orig_GMSClientParametersUpdater_updateTyped)(id, SEL, id) = NULL;

static void (*orig_GMSClientParametersFlagDataSource_updateMap)(id, SEL, id, id) = NULL;
static BOOL (*orig_GMSClientParametersFlagDataSource_getBool)(id, SEL, BOOL *, NSString *) = NULL;

static BOOL hook_GMSClientParameters_updateParamGroup(id self, SEL _cmd, id group) {
    GMPatchParameterGroupProto(group);
    return orig_GMSClientParameters_updateParamGroup(self, _cmd, group);
}

static BOOL hook_GMSClientParameters_updateTypedParamGroup(id self, SEL _cmd, id group) {
    GMPatchParameterGroupProto(group);
    return orig_GMSClientParameters_updateTypedParamGroup(self, _cmd, group);
}

static void hook_GMSClientParameters_handleResp(id self, SEL _cmd, id resp) {
    GMPatchClientParametersContainer(resp);
    orig_GMSClientParameters_handleResp(self, _cmd, resp);
}

static id hook_GMSClientParameters_reloadSaved(id self, SEL _cmd) {
    id saved = orig_GMSClientParameters_reloadSaved(self, _cmd);
    GMPatchClientParametersContainer(saved);
    return saved;
}

static void hook_GMSClientParameters_paramsDidFinishUpdating(id self, SEL _cmd) {
    orig_GMSClientParameters_paramsDidFinishUpdating(self, _cmd);
    if (atomic_load(&gMotoNeedsClientParamsRefetch) &&
        !atomic_exchange(&gMotoDidTriggerRefetch, true)) {
        if ([self respondsToSelector:@selector(refetchClientParameters)]) {
            id retainedSelf = [self retain];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if ([retainedSelf respondsToSelector:@selector(refetchClientParameters)]) {
                    ((void (*)(id, SEL))objc_msgSend)(retainedSelf, @selector(refetchClientParameters));
                }
                [retainedSelf release];
            });
        }
    }
}

static BOOL hook_AZAppClientParameters_updateTypedParamGroup(id self, SEL _cmd, id group) {
    GMPatchParameterGroupProto(group);
    return orig_AZAppClientParameters_updateTypedParamGroup(self, _cmd, group);
}

static void hook_AZAppClientParameters_handleResp(id self, SEL _cmd, id resp) {
    GMPatchClientParametersContainer(resp);
    orig_AZAppClientParameters_handleResp(self, _cmd, resp);
}

static BOOL hook_GMSClientParametersUpdater_updateTyped(id self, SEL _cmd, id group) {
    GMPatchParameterGroupProto(group);
    return orig_GMSClientParametersUpdater_updateTyped(self, _cmd, group);
}

static void hook_GMSClientParametersFlagDataSource_updateMap(id self, SEL _cmd, id map, id completion) {
    GMPatchClientParametersContainer(map);
    orig_GMSClientParametersFlagDataSource_updateMap(self, _cmd, map, completion);
}

static BOOL hook_GMSClientParametersFlagDataSource_getBool(id self, SEL _cmd, BOOL *outVal, NSString *keyPath) {
    if (gm_moto_is_two_wheeler_keypath(GMUTF8OrNull(keyPath))) {
        if (outVal != NULL) {
            *outVal = YES;
        }
        return YES;
    }
    return orig_GMSClientParametersFlagDataSource_getBool(self, _cmd, outVal, keyPath);
}

static BOOL (*orig_AZTwoWheelerParameters_updateProto)(id, SEL, id) = NULL;
static id (*orig_AZTwoWheelerParameters_getter)(id, SEL) = NULL;

static BOOL hook_AZTwoWheelerParameters_updateProto(id self, SEL _cmd, id group) {
    GMPatchParameterGroupProto(group);
    return orig_AZTwoWheelerParameters_updateProto(self, _cmd, group);
}

static id hook_AZTwoWheelerParameters_getter(id self, SEL _cmd) {
    id orig = orig_AZTwoWheelerParameters_getter(self, _cmd);
    if (orig != nil && GMTwoWheelerProtoIsEnabled(orig)) {
        return orig;
    }
    if (orig != nil) {
        id copy = [[orig copy] autorelease];
        if (copy != nil) {
            GMPatchTwoWheelerProtoInPlace(copy);
            return copy;
        }
        GMPatchTwoWheelerProtoInPlace(orig);
        return orig;
    }
    Class twCls = objc_getClass("GMMTwoWheelerParametersProto");
    if (twCls != Nil) {
        id created = [[[twCls alloc] init] autorelease];
        GMPatchTwoWheelerProtoInPlace(created);
        return created;
    }
    return nil;
}

static BOOL (*orig_GMSEnableFeatureParameters_updateProto)(id, SEL, id) = NULL;
static id (*orig_GMSEnableFeatureParameters_getter)(id, SEL) = NULL;

static BOOL hook_GMSEnableFeatureParameters_updateProto(id self, SEL _cmd, id group) {
    GMPatchParameterGroupProto(group);
    return orig_GMSEnableFeatureParameters_updateProto(self, _cmd, group);
}

static id hook_GMSEnableFeatureParameters_getter(id self, SEL _cmd) {
    id orig = orig_GMSEnableFeatureParameters_getter(self, _cmd);
    if (orig != nil && GMEnableFeaturesProtoHasTwoWheeler(orig)) {
        return orig;
    }
    if (orig != nil) {
        id copy = [[orig copy] autorelease];
        if (copy != nil) {
            GMPatchEnableFeaturesProtoInPlace(copy);
            return copy;
        }
        GMPatchEnableFeaturesProtoInPlace(orig);
        return orig;
    }
    Class efCls = objc_getClass("GMMCPEnableFeatureParametersProto");
    if (efCls != Nil) {
        id created = [[[efCls alloc] init] autorelease];
        GMPatchEnableFeaturesProtoInPlace(created);
        return created;
    }
    return nil;
}

static BOOL (*orig_AZTwoWheelerFlags_override)(id, SEL) = NULL;
static id (*orig_AZTwoWheelerFlags_modeFlag)(id, SEL) = NULL;
static id (*orig_AZTwoWheelerFlags_stickyFlag)(id, SEL) = NULL;
static id (*orig_AZTwoWheelerFlags_enrouteFlag)(id, SEL) = NULL;
static id (*orig_AZTwoWheelerFlags_commuteFlag)(id, SEL) = NULL;
static id (*orig_AZTwoWheelerFlags_promosFlag)(id, SEL) = NULL;

static BOOL hook_AZTwoWheelerFlags_override(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    (void)orig_AZTwoWheelerFlags_override;
    return YES;
}

static id hook_AZTwoWheelerFlags_modeFlag(id self, SEL _cmd) {
    id flag = orig_AZTwoWheelerFlags_modeFlag(self, _cmd);
    GMMarkFlagForcedTrue(flag);
    return flag;
}

static id hook_AZTwoWheelerFlags_stickyFlag(id self, SEL _cmd) {
    id flag = orig_AZTwoWheelerFlags_stickyFlag(self, _cmd);
    GMMarkFlagForcedTrue(flag);
    return flag;
}

static id hook_AZTwoWheelerFlags_enrouteFlag(id self, SEL _cmd) {
    id flag = orig_AZTwoWheelerFlags_enrouteFlag(self, _cmd);
    GMMarkFlagForcedTrue(flag);
    return flag;
}

static id hook_AZTwoWheelerFlags_commuteFlag(id self, SEL _cmd) {
    id flag = orig_AZTwoWheelerFlags_commuteFlag(self, _cmd);
    GMMarkFlagForcedTrue(flag);
    return flag;
}

static id hook_AZTwoWheelerFlags_promosFlag(id self, SEL _cmd) {
    id flag = orig_AZTwoWheelerFlags_promosFlag(self, _cmd);
    GMMarkFlagForcedTrue(flag);
    return flag;
}

static BOOL (*orig_AZBoolExperimentFlag_isEnabled)(id, SEL) = NULL;
static BOOL (*orig_AZBoolExperimentFlag_peekIsEnabled)(id, SEL) = NULL;

static BOOL hook_AZBoolExperimentFlag_isEnabled(id self, SEL _cmd) {
    if (objc_getAssociatedObject(self, kGMMotoForcedTrueFlagKey) != nil) {
        return YES;
    }
    return orig_AZBoolExperimentFlag_isEnabled(self, _cmd);
}

static BOOL hook_AZBoolExperimentFlag_peekIsEnabled(id self, SEL _cmd) {
    if (objc_getAssociatedObject(self, kGMMotoForcedTrueFlagKey) != nil) {
        return YES;
    }
    return orig_AZBoolExperimentFlag_peekIsEnabled(self, _cmd);
}

static BOOL (*orig_AZDirectionsUtils_isTwoWheelerModeEnabled)(id, SEL, id) = NULL;
static BOOL (*orig_AZDRouteOptionsSectionManager_shouldShowTwoWheeler)(id, SEL) = NULL;

static BOOL hook_AZDirectionsUtils_isTwoWheelerModeEnabled(id self, SEL _cmd, id params) {
    (void)self;
    (void)_cmd;
    (void)orig_AZDirectionsUtils_isTwoWheelerModeEnabled;
    (void)params;
    return YES;
}

static BOOL hook_AZDRouteOptionsSectionManager_shouldShowTwoWheeler(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    (void)orig_AZDRouteOptionsSectionManager_shouldShowTwoWheeler;
    return YES;
}

/* -------------------------------------------------------------------------- */
/* Layer 4: Directions UI Controls & Outgoing Directions Requests             */
/* -------------------------------------------------------------------------- */

static BOOL (*orig_AZTravelModeControl_twoWheelerEnabled)(id, SEL) = NULL;
static void (*orig_AZTravelModeControl_setModes)(id, SEL, BOOL, BOOL, BOOL, BOOL) = NULL;

static BOOL hook_AZTravelModeControl_twoWheelerEnabled(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    (void)orig_AZTravelModeControl_twoWheelerEnabled;
    return YES;
}

static void hook_AZTravelModeControl_setModes(id self, SEL _cmd,
                                              BOOL bicycling,
                                              BOOL twoWheeler,
                                              BOOL flight,
                                              BOOL taxi) {
    (void)twoWheeler;
    orig_AZTravelModeControl_setModes(self, _cmd, bicycling, YES, flight, taxi);
}

static void (*orig_AZDirectionsHeaderView_setModes)(id, SEL, BOOL, BOOL, BOOL, BOOL) = NULL;
static id (*orig_AZDirectionsHeaderView_travelModeControlFor)(id, SEL, int, BOOL, BOOL, BOOL, BOOL) = NULL;
static id (*orig_AZMultiWaypointHeaderView_travelModeControlFor)(id, SEL, int, BOOL, BOOL, BOOL, BOOL) = NULL;

static id (*orig_AZDirectionsHeaderView_cls_search)(
    id, SEL, CGRect, id, int, BOOL, BOOL, BOOL, id, id, BOOL, BOOL, BOOL, id, id) = NULL;
static id (*orig_AZDirectionsHeaderView_cls_invalid)(
    id, SEL, CGRect, id, int, BOOL, BOOL, BOOL, id, id, BOOL, BOOL, BOOL, id, id) = NULL;
static id (*orig_AZDirectionsHeaderView_init1)(
    id, SEL, CGRect, id, int, BOOL, BOOL, BOOL, BOOL, id, id, BOOL, BOOL, BOOL, id, id) = NULL;
static id (*orig_AZDirectionsHeaderView_init2)(
    id, SEL, CGRect, id, int, BOOL, BOOL, BOOL, BOOL, id, id, BOOL, BOOL, BOOL, BOOL, id, id) = NULL;

static void hook_AZDirectionsHeaderView_setModes(id self, SEL _cmd,
                                                 BOOL bicycling,
                                                 BOOL twoWheeler,
                                                 BOOL flight,
                                                 BOOL taxi) {
    (void)twoWheeler;
    orig_AZDirectionsHeaderView_setModes(self, _cmd, bicycling, YES, flight, taxi);
}

static id hook_AZDirectionsHeaderView_travelModeControlFor(id self, SEL _cmd,
                                                           int travelMode,
                                                           BOOL bicycling,
                                                           BOOL twoWheeler,
                                                           BOOL flight,
                                                           BOOL taxi) {
    (void)twoWheeler;
    return orig_AZDirectionsHeaderView_travelModeControlFor(
        self, _cmd, travelMode, bicycling, YES, flight, taxi);
}

static id hook_AZMultiWaypointHeaderView_travelModeControlFor(id self, SEL _cmd,
                                                              int travelMode,
                                                              BOOL bicycling,
                                                              BOOL twoWheeler,
                                                              BOOL flight,
                                                              BOOL taxi) {
    (void)twoWheeler;
    return orig_AZMultiWaypointHeaderView_travelModeControlFor(
        self, _cmd, travelMode, bicycling, YES, flight, taxi);
}

static id hook_AZDirectionsHeaderView_cls_search(
    id self, SEL _cmd, CGRect frame, id search, int travelMode,
    BOOL bicycling, BOOL twoWheeler, BOOL flight,
    id clientParams, id userDefaults, BOOL cardStack,
    BOOL taxi, BOOL fusebox, id clock, id deps) {
    (void)twoWheeler;
    return orig_AZDirectionsHeaderView_cls_search(
        self, _cmd, frame, search, travelMode,
        bicycling, YES, flight,
        clientParams, userDefaults, cardStack,
        taxi, fusebox, clock, deps);
}

static id hook_AZDirectionsHeaderView_cls_invalid(
    id self, SEL _cmd, CGRect frame, id invalidSearch, int travelMode,
    BOOL bicycling, BOOL twoWheeler, BOOL flight,
    id clientParams, id userDefaults, BOOL cardStack,
    BOOL taxi, BOOL fusebox, id clock, id deps) {
    (void)twoWheeler;
    return orig_AZDirectionsHeaderView_cls_invalid(
        self, _cmd, frame, invalidSearch, travelMode,
        bicycling, YES, flight,
        clientParams, userDefaults, cardStack,
        taxi, fusebox, clock, deps);
}

static id hook_AZDirectionsHeaderView_init1(
    id self, SEL _cmd, CGRect frame, id search, int travelMode,
    BOOL fusebox, BOOL bicycling, BOOL twoWheeler, BOOL flight,
    id clientParams, id userDefaults, BOOL cardStack,
    BOOL taxi, BOOL startPageMode, id clock, id deps) {
    (void)twoWheeler;
    return orig_AZDirectionsHeaderView_init1(
        self, _cmd, frame, search, travelMode,
        fusebox, bicycling, YES, flight,
        clientParams, userDefaults, cardStack,
        taxi, startPageMode, clock, deps);
}

static id hook_AZDirectionsHeaderView_init2(
    id self, SEL _cmd, CGRect frame, id search, int travelMode,
    BOOL fusebox, BOOL bicycling, BOOL twoWheeler, BOOL flight,
    id clientParams, id userDefaults, BOOL cardStack,
    BOOL taxi, BOOL startPageMode, BOOL enableDrag, id clock, id deps) {
    (void)twoWheeler;
    return orig_AZDirectionsHeaderView_init2(
        self, _cmd, frame, search, travelMode,
        fusebox, bicycling, YES, flight,
        clientParams, userDefaults, cardStack,
        taxi, startPageMode, enableDrag, clock, deps);
}

/* Outgoing Directions Request Builders & Transport Hooks */

static id (*orig_GMSDSearchOptions_optionsWithMode)(id, SEL, int) = NULL;
static id (*orig_GMSDSearchOptions_optionsForSearch)(id, SEL, int) = NULL;
static id (*orig_GMSDSearchOptions_optionsForReroute)(id, SEL, int, id, id) = NULL;
static id (*orig_GMSDSearchOptions_optionsForTripUpdate)(id, SEL, int, id, double, id) = NULL;

static id hook_GMSDSearchOptions_optionsWithMode(id self, SEL _cmd, int travelMode) {
    id opts = orig_GMSDSearchOptions_optionsWithMode(self, _cmd, travelMode);
    GMPatchDirectionsRequestAny(opts, YES);
    return opts;
}

static id hook_GMSDSearchOptions_optionsForSearch(id self, SEL _cmd, int travelMode) {
    id opts = orig_GMSDSearchOptions_optionsForSearch(self, _cmd, travelMode);
    GMPatchDirectionsRequestAny(opts, YES);
    return opts;
}

static id hook_GMSDSearchOptions_optionsForReroute(id self, SEL _cmd, int travelMode, id rerouteToken, id trafficToken) {
    id opts = orig_GMSDSearchOptions_optionsForReroute(self, _cmd, travelMode, rerouteToken, trafficToken);
    GMPatchDirectionsRequestAny(opts, NO);
    return opts;
}

static id hook_GMSDSearchOptions_optionsForTripUpdate(id self, SEL _cmd, int travelMode, id tripToken, double dist, id trafficToken) {
    id opts = orig_GMSDSearchOptions_optionsForTripUpdate(self, _cmd, travelMode, tripToken, dist, trafficToken);
    GMPatchDirectionsRequestAny(opts, NO);
    return opts;
}

static void (*orig_DirectionsService_appendInfo)(id, SEL, id) = NULL;
static void (*orig_DirectionsService_appendInfoNav)(id, SEL, id) = NULL;
static void (*orig_AZDirectionsService_appendInfo)(id, SEL, id) = NULL;
static void (*orig_AZDirectionsService_appendInfoNav)(id, SEL, id) = NULL;
static id (*orig_AZHybridDirectionsService_hybrid)(id, SEL, id, unsigned long long, id, id) = NULL;
static void (*orig_GMSMobileMapsDirectionsService_get)(id, SEL, id, id) = NULL;
static id (*orig_GMSMobileMapsDirectionsService_rpc)(id, SEL, id, id) = NULL;
static void (*orig_GMMMobileMapsDirectionsService_get)(id, SEL, id, id) = NULL;
static id (*orig_GMMMobileMapsDirectionsService_rpc)(id, SEL, id, id) = NULL;
static id (*orig_GMMMobileMapsDirectionsService_msg)(id, SEL, id, id, id) = NULL;
static void (*orig_GMSRPCClient_call)(id, SEL, const void *, id, id, id) = NULL;

static void hook_DirectionsService_appendInfo(id self, SEL _cmd, id req) {
    orig_DirectionsService_appendInfo(self, _cmd, req);
    GMPatchDirectionsRequestAny(req, YES);
}

static void hook_DirectionsService_appendInfoNav(id self, SEL _cmd, id req) {
    orig_DirectionsService_appendInfoNav(self, _cmd, req);
    GMPatchDirectionsRequestAny(req, NO);
}

static void hook_AZDirectionsService_appendInfo(id self, SEL _cmd, id req) {
    orig_AZDirectionsService_appendInfo(self, _cmd, req);
    GMPatchDirectionsRequestAny(req, YES);
}

static void hook_AZDirectionsService_appendInfoNav(id self, SEL _cmd, id req) {
    orig_AZDirectionsService_appendInfoNav(self, _cmd, req);
    GMPatchDirectionsRequestAny(req, NO);
}

static id hook_AZHybridDirectionsService_hybrid(id self, SEL _cmd, id req, unsigned long long fetchMode, id queue, id handler) {
    GMPatchDirectionsRequestAny(req, NO);
    return orig_AZHybridDirectionsService_hybrid(self, _cmd, req, fetchMode, queue, handler);
}

static void hook_GMSMobileMapsDirectionsService_get(id self, SEL _cmd, id req, id handler) {
    GMPatchDirectionsRequestAny(req, NO);
    orig_GMSMobileMapsDirectionsService_get(self, _cmd, req, handler);
}

static id hook_GMSMobileMapsDirectionsService_rpc(id self, SEL _cmd, id req, id handler) {
    GMPatchDirectionsRequestAny(req, NO);
    return orig_GMSMobileMapsDirectionsService_rpc(self, _cmd, req, handler);
}

static void hook_GMMMobileMapsDirectionsService_get(id self, SEL _cmd, id req, id handler) {
    GMPatchDirectionsRequestAny(req, NO);
    orig_GMMMobileMapsDirectionsService_get(self, _cmd, req, handler);
}

static id hook_GMMMobileMapsDirectionsService_rpc(id self, SEL _cmd, id req, id handler) {
    GMPatchDirectionsRequestAny(req, NO);
    return orig_GMMMobileMapsDirectionsService_rpc(self, _cmd, req, handler);
}

static id hook_GMMMobileMapsDirectionsService_msg(id self, SEL _cmd, id req, id respHandler, id callOpts) {
    GMPatchDirectionsRequestAny(req, NO);
    return orig_GMMMobileMapsDirectionsService_msg(self, _cmd, req, respHandler, callOpts);
}

static void hook_GMSRPCClient_call(id self, SEL _cmd, const void *desc, id req, id opts, id completion) {
    GMPatchDirectionsRequestAny(req, NO);
    orig_GMSRPCClient_call(self, _cmd, desc, req, opts, completion);
}

/* -------------------------------------------------------------------------- */
/* Layer 5: Sideload Persistence (Own-Sandbox Keychain & App Group Fallback)  */
/* -------------------------------------------------------------------------- */

static NSString *GMResolveOwnKeychainAccessGroup(void) {
    static NSString *sOwnAccessGroup = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *probeKey = @"com.gmapsmoto.probe.accessgroup";
        NSDictionary *deleteQuery = @{
            (id)kSecClass : (id)kSecClassGenericPassword,
            (id)kSecAttrAccount : probeKey,
            (id)kSecAttrService : probeKey,
        };
        SecItemDelete((CFDictionaryRef)deleteQuery);

        const char oneByte = '1';
        NSDictionary *addQuery = @{
            (id)kSecClass : (id)kSecClassGenericPassword,
            (id)kSecAttrAccount : probeKey,
            (id)kSecAttrService : probeKey,
            (id)kSecAttrAccessible : (id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            (id)kSecValueData : [NSData dataWithBytes:&oneByte length:1],
            (id)kSecReturnAttributes : @YES,
        };
        CFTypeRef cfResult = NULL;
        OSStatus status = SecItemAdd((CFDictionaryRef)addQuery, &cfResult);
        if (status == errSecSuccess && cfResult != NULL) {
            if (CFGetTypeID(cfResult) == CFDictionaryGetTypeID()) {
                NSDictionary *attrs = (NSDictionary *)cfResult;
                id ag = attrs[(id)kSecAttrAccessGroup];
                if ([ag isKindOfClass:[NSString class]] && [(NSString *)ag length] > 0) {
                    sOwnAccessGroup = [(NSString *)ag copy];
                }
            }
            CFRelease(cfResult);
        }
        SecItemDelete((CFDictionaryRef)deleteQuery);
    });
    return sOwnAccessGroup;
}

static NSString *GMPreferredAccessGroup(NSString *orig) {
    NSString *own = GMResolveOwnKeychainAccessGroup();
    return own != nil ? own : orig;
}

static id GMSanitizeKeychainDict(id dict, BOOL stripCompletely) {
    if (dict == nil || ![dict isKindOfClass:[NSDictionary class]]) {
        return dict;
    }
    NSDictionary *src = (NSDictionary *)dict;
    id rawGroup = src[(id)kSecAttrAccessGroup];
    if (rawGroup == nil) {
        return dict;
    }
    const char *cGroup = GMUTF8OrNull(rawGroup);
    NSString *own = GMResolveOwnKeychainAccessGroup();
    const char *cOwn = GMUTF8OrNull(own);
    if (!stripCompletely && !gm_moto_should_rewrite_access_group(cGroup, cOwn)) {
        return dict;
    }
    NSMutableDictionary *mut = [[src mutableCopy] autorelease];
    if (gm_moto_is_restricted_sso_access_group(cGroup) && mut[(id)kSecAttrCreator] == nil) {
        /* FourCharCode 'SSOR' keeps restricted SSO queries isolated from normal accounts. */
        mut[(id)kSecAttrCreator] = @(0x53534F52U);
    }
    if (stripCompletely || own == nil) {
        [mut removeObjectForKey:(id)kSecAttrAccessGroup];
    } else {
        mut[(id)kSecAttrAccessGroup] = own;
    }
    return mut;
}

static NSURL *GMLocalFallbackAppGroupURL(NSString *groupIdentifier) {
    const char *cGroup = GMUTF8OrNull(groupIdentifier);
    char safeName[256];
    if (!gm_moto_sanitize_group_id(cGroup, safeName, sizeof(safeName))) {
        return nil;
    }
    NSArray *dirs = NSSearchPathForDirectoriesInDomains(
        NSApplicationSupportDirectory, NSUserDomainMask, YES);
    NSString *appSupport = [dirs firstObject];
    if (appSupport == nil || [appSupport length] == 0) {
        return nil;
    }
    NSString *baseDir = [appSupport stringByAppendingPathComponent:@"GMMotoAppGroups"];
    NSString *groupDir = [baseDir stringByAppendingPathComponent:[NSString stringWithUTF8String:safeName]];
    NSURL *url = [NSURL fileURLWithPath:groupDir isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:url
                             withIntermediateDirectories:YES
                                              attributes:nil
                                                   error:NULL];
    return url;
}

/* App Group & NSUserDefaults Hooks */
static NSURL *(*orig_NSFileManager_containerURL)(id, SEL, NSString *) = NULL;
static NSURL *(*orig_PCCFileManagerProxyImpl_containerURL)(id, SEL, NSString *) = NULL;
static id (*orig_NSUserDefaults_initWithSuiteName)(id, SEL, NSString *) = NULL;

static NSURL *hook_NSFileManager_containerURL(id self, SEL _cmd, NSString *groupIdentifier) {
    NSURL *orig = orig_NSFileManager_containerURL(self, _cmd, groupIdentifier);
    if (orig != nil) {
        return orig;
    }
    return GMLocalFallbackAppGroupURL(groupIdentifier);
}

static NSURL *hook_PCCFileManagerProxyImpl_containerURL(id self, SEL _cmd, NSString *groupIdentifier) {
    NSURL *orig = orig_PCCFileManagerProxyImpl_containerURL(self, _cmd, groupIdentifier);
    if (orig != nil) {
        return orig;
    }
    return GMLocalFallbackAppGroupURL(groupIdentifier);
}

static id hook_NSUserDefaults_initWithSuiteName(id self, SEL _cmd, NSString *suiteName) {
    if (gm_moto_is_app_group_identifier(GMUTF8OrNull(suiteName)) &&
        orig_NSFileManager_containerURL != NULL) {
        NSURL *realURL = orig_NSFileManager_containerURL(
            [NSFileManager defaultManager],
            @selector(containerURLForSecurityApplicationGroupIdentifier:),
            suiteName);
        if (realURL == nil) {
            return orig_NSUserDefaults_initWithSuiteName(self, _cmd, nil);
        }
    }
    return orig_NSUserDefaults_initWithSuiteName(self, _cmd, suiteName);
}

/* Keychain Access Group & Private Keychain Hooks */
static BOOL (*orig_SSOKeychainHelper_usePrivate)(id, SEL) = NULL;
static void (*orig_SSOKeychainHelper_setUsePrivate)(id, SEL, BOOL) = NULL;
static NSString *(*orig_SSOKeychainHelper_accessGroup)(id, SEL) = NULL;
static NSString *(*orig_SSOKeychainHelper_sharedAccessGroup)(id, SEL) = NULL;
static BOOL (*orig_SSOConfiguration_usePrivate)(id, SEL) = NULL;
static void (*orig_SSOConfiguration_setUsePrivate)(id, SEL, BOOL) = NULL;
static NSString *(*orig_SSOConfiguration_appIdentifier)(id, SEL) = NULL;
static void (*orig_SSOConfiguration_setAppIdentifier)(id, SEL, NSString *) = NULL;
static NSString *(*orig_SSOConfiguration_appScheme)(id, SEL) = NULL;
static void (*orig_SSOSafariSignIn_signIn)(id, SEL, NSURL *, id, id) = NULL;
static void (*orig_NSMutableURLRequest_setValue)(id, SEL, NSString *, NSString *) = NULL;

static NSString *GMCanonicalGoogleMapsBundleID(void) {
    return @"com.google.Maps";
}

static NSString *GMActualMainBundleID(void) {
    static NSString *sRealID = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        sRealID = bid ? [bid copy] : @"";
    });
    return sRealID;
}

static NSString *hook_SSOConfiguration_appIdentifier(id self, SEL _cmd) {
    (void)self; (void)_cmd; (void)orig_SSOConfiguration_appIdentifier;
    return GMCanonicalGoogleMapsBundleID();
}

static void hook_SSOConfiguration_setAppIdentifier(id self, SEL _cmd, NSString *appID) {
    (void)appID;
    orig_SSOConfiguration_setAppIdentifier(self, _cmd, GMCanonicalGoogleMapsBundleID());
}

static NSString *hook_SSOConfiguration_appScheme(id self, SEL _cmd) {
    NSString *scheme = orig_SSOConfiguration_appScheme(self, _cmd);
    NSString *realID = GMActualMainBundleID();
    if (scheme == nil ||
        (realID.length > 0 && ![realID isEqualToString:GMCanonicalGoogleMapsBundleID()] &&
         [scheme isEqualToString:realID])) {
        return GMCanonicalGoogleMapsBundleID();
    }
    return scheme;
}

static void hook_SSOSafariSignIn_signIn(id self, SEL _cmd, NSURL *url, id anchor, id completion) {
    NSURL *patchedURL = url;
    NSString *realID = GMActualMainBundleID();
    if (url != nil && realID.length > 0 && ![realID isEqualToString:GMCanonicalGoogleMapsBundleID()]) {
        NSString *abs = [url absoluteString];
        if (abs != nil && [abs rangeOfString:realID].location != NSNotFound) {
            NSString *fixed = [abs stringByReplacingOccurrencesOfString:realID
                                                             withString:GMCanonicalGoogleMapsBundleID()];
            NSURL *candidate = [NSURL URLWithString:fixed];
            if (candidate != nil) {
                patchedURL = candidate;
            }
        }
    }
    orig_SSOSafariSignIn_signIn(self, _cmd, patchedURL, anchor, completion);
}

static void hook_NSMutableURLRequest_setValue(id self, SEL _cmd, NSString *value, NSString *field) {
    if (field != nil && value != nil &&
        [field caseInsensitiveCompare:@"X-Ios-Bundle-Identifier"] == NSOrderedSame) {
        NSString *realID = GMActualMainBundleID();
        if (realID.length > 0 && ![realID isEqualToString:GMCanonicalGoogleMapsBundleID()] &&
            [value isEqualToString:realID]) {
            orig_NSMutableURLRequest_setValue(self, _cmd, GMCanonicalGoogleMapsBundleID(), field);
            return;
        }
    }
    orig_NSMutableURLRequest_setValue(self, _cmd, value, field);
}

static BOOL hook_SSOKeychainHelper_usePrivate(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    (void)orig_SSOKeychainHelper_usePrivate;
    return YES;
}

static void hook_SSOKeychainHelper_setUsePrivate(id self, SEL _cmd, BOOL flag) {
    (void)flag;
    orig_SSOKeychainHelper_setUsePrivate(self, _cmd, YES);
}

static NSString *hook_SSOKeychainHelper_accessGroup(id self, SEL _cmd) {
    NSString *orig = orig_SSOKeychainHelper_accessGroup(self, _cmd);
    return GMPreferredAccessGroup(orig);
}

static NSString *hook_SSOKeychainHelper_sharedAccessGroup(id self, SEL _cmd) {
    NSString *orig = orig_SSOKeychainHelper_sharedAccessGroup(self, _cmd);
    return GMPreferredAccessGroup(orig);
}

static BOOL hook_SSOConfiguration_usePrivate(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    (void)orig_SSOConfiguration_usePrivate;
    return YES;
}

static void hook_SSOConfiguration_setUsePrivate(id self, SEL _cmd, BOOL flag) {
    (void)flag;
    orig_SSOConfiguration_setUsePrivate(self, _cmd, YES);
}

static NSString *(*orig_SSOFolsomKeychainUtils_sharedAccessGroup)(id, SEL) = NULL;
static NSString *(*orig_ULRKeychain_accessGroup)(id, SEL) = NULL;
static BOOL (*orig_ULRKeychain_hasAccess)(id, SEL) = NULL;
static BOOL (*orig_ULRKeychain_meetsConstraints)(id, SEL, NSError **) = NULL;
static NSString *(*orig_FitbitStorage_accessGroupWithSuffix)(id, SEL, NSString *) = NULL;
static NSString *(*orig_YTMXSDKKeychain_accessGroupWithSuffix)(id, SEL, NSString *) = NULL;
static NSString *(*orig_GNPTINKUtils_prefixedAccessGroup)(id, SEL, NSString *) = NULL;
static NSString *(*orig_CHMConfiguration_keychainAccessGroup)(id, SEL) = NULL;
static NSString *(*orig_CHMEncryption_accessGroup)(id, SEL) = NULL;
static NSString *(*orig_GNPEncryptionConfig_keychainAccessGroup)(id, SEL) = NULL;

static NSString *hook_SSOFolsomKeychainUtils_sharedAccessGroup(id self, SEL _cmd) {
    return GMPreferredAccessGroup(orig_SSOFolsomKeychainUtils_sharedAccessGroup(self, _cmd));
}

static NSString *hook_ULRKeychain_accessGroup(id self, SEL _cmd) {
    return GMPreferredAccessGroup(orig_ULRKeychain_accessGroup(self, _cmd));
}

static BOOL hook_ULRKeychain_hasAccess(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    (void)orig_ULRKeychain_hasAccess;
    return YES;
}

static BOOL hook_ULRKeychain_meetsConstraints(id self, SEL _cmd, NSError **outError) {
    (void)self;
    (void)_cmd;
    (void)orig_ULRKeychain_meetsConstraints;
    if (outError != NULL) {
        *outError = nil;
    }
    return YES;
}

static NSString *hook_FitbitStorage_accessGroupWithSuffix(id self, SEL _cmd, NSString *suffix) {
    return GMPreferredAccessGroup(orig_FitbitStorage_accessGroupWithSuffix(self, _cmd, suffix));
}

static NSString *hook_YTMXSDKKeychain_accessGroupWithSuffix(id self, SEL _cmd, NSString *suffix) {
    return GMPreferredAccessGroup(orig_YTMXSDKKeychain_accessGroupWithSuffix(self, _cmd, suffix));
}

static NSString *hook_GNPTINKUtils_prefixedAccessGroup(id self, SEL _cmd, NSString *suffix) {
    return GMPreferredAccessGroup(orig_GNPTINKUtils_prefixedAccessGroup(self, _cmd, suffix));
}

static NSString *hook_CHMConfiguration_keychainAccessGroup(id self, SEL _cmd) {
    return GMPreferredAccessGroup(orig_CHMConfiguration_keychainAccessGroup(self, _cmd));
}

static NSString *hook_CHMEncryption_accessGroup(id self, SEL _cmd) {
    return GMPreferredAccessGroup(orig_CHMEncryption_accessGroup(self, _cmd));
}

static NSString *hook_GNPEncryptionConfig_keychainAccessGroup(id self, SEL _cmd) {
    return GMPreferredAccessGroup(orig_GNPEncryptionConfig_keychainAccessGroup(self, _cmd));
}

/* SecItem Query Sanitizers (with -34018 retry fallback) */
static int (*orig_SSOKeychainCore_add)(id, SEL, id, id *) = NULL;
static int (*orig_SSOKeychainCore_copy)(id, SEL, id, id *) = NULL;
static int (*orig_SSOKeychainCore_update)(id, SEL, id, id) = NULL;
static int (*orig_SSOKeychainCore_delete)(id, SEL, id) = NULL;

static int hook_SSOKeychainCore_add(id self, SEL _cmd, id query, id *result) {
    int st = orig_SSOKeychainCore_add(self, _cmd, GMSanitizeKeychainDict(query, NO), result);
    if (st == errSecMissingEntitlement) {
        st = orig_SSOKeychainCore_add(self, _cmd, GMSanitizeKeychainDict(query, YES), result);
    }
    return st;
}

static int hook_SSOKeychainCore_copy(id self, SEL _cmd, id query, id *result) {
    int st = orig_SSOKeychainCore_copy(self, _cmd, GMSanitizeKeychainDict(query, NO), result);
    if (st == errSecMissingEntitlement) {
        st = orig_SSOKeychainCore_copy(self, _cmd, GMSanitizeKeychainDict(query, YES), result);
    }
    return st;
}

static int hook_SSOKeychainCore_update(id self, SEL _cmd, id query, id value) {
    int st = orig_SSOKeychainCore_update(self, _cmd,
                                         GMSanitizeKeychainDict(query, NO),
                                         GMSanitizeKeychainDict(value, NO));
    if (st == errSecMissingEntitlement) {
        st = orig_SSOKeychainCore_update(self, _cmd,
                                         GMSanitizeKeychainDict(query, YES),
                                         GMSanitizeKeychainDict(value, YES));
    }
    return st;
}

static int hook_SSOKeychainCore_delete(id self, SEL _cmd, id query) {
    int st = orig_SSOKeychainCore_delete(self, _cmd, GMSanitizeKeychainDict(query, NO));
    if (st == errSecMissingEntitlement) {
        st = orig_SSOKeychainCore_delete(self, _cmd, GMSanitizeKeychainDict(query, YES));
    }
    return st;
}

static int (*orig_FolsomUtils_add)(id, SEL, id, id *) = NULL;
static int (*orig_FolsomUtils_copy)(id, SEL, id, id *) = NULL;
static int (*orig_FolsomSvc_update)(id, SEL, id, id) = NULL;
static int (*orig_FolsomSvc_delete)(id, SEL, id) = NULL;

static int hook_FolsomUtils_add(id self, SEL _cmd, id query, id *result) {
    int st = orig_FolsomUtils_add(self, _cmd, GMSanitizeKeychainDict(query, NO), result);
    if (st == errSecMissingEntitlement) {
        st = orig_FolsomUtils_add(self, _cmd, GMSanitizeKeychainDict(query, YES), result);
    }
    return st;
}

static int hook_FolsomUtils_copy(id self, SEL _cmd, id query, id *result) {
    int st = orig_FolsomUtils_copy(self, _cmd, GMSanitizeKeychainDict(query, NO), result);
    if (st == errSecMissingEntitlement) {
        st = orig_FolsomUtils_copy(self, _cmd, GMSanitizeKeychainDict(query, YES), result);
    }
    return st;
}

static int hook_FolsomSvc_update(id self, SEL _cmd, id query, id value) {
    int st = orig_FolsomSvc_update(self, _cmd,
                                   GMSanitizeKeychainDict(query, NO),
                                   GMSanitizeKeychainDict(value, NO));
    if (st == errSecMissingEntitlement) {
        st = orig_FolsomSvc_update(self, _cmd,
                                   GMSanitizeKeychainDict(query, YES),
                                   GMSanitizeKeychainDict(value, YES));
    }
    return st;
}

static int hook_FolsomSvc_delete(id self, SEL _cmd, id query) {
    int st = orig_FolsomSvc_delete(self, _cmd, GMSanitizeKeychainDict(query, NO));
    if (st == errSecMissingEntitlement) {
        st = orig_FolsomSvc_delete(self, _cmd, GMSanitizeKeychainDict(query, YES));
    }
    return st;
}

static id (*orig_GULKeychainUtils_get)(id, SEL, id, NSError **) = NULL;
static BOOL (*orig_GULKeychainUtils_set)(id, SEL, id, id, NSError **) = NULL;
static BOOL (*orig_GULKeychainUtils_remove)(id, SEL, id, NSError **) = NULL;
static id (*orig_GULKeychainStorage_query)(id, SEL, id, NSString *) = NULL;

static id hook_GULKeychainUtils_get(id self, SEL _cmd, id query, NSError **err) {
    return orig_GULKeychainUtils_get(self, _cmd, GMSanitizeKeychainDict(query, NO), err);
}

static BOOL hook_GULKeychainUtils_set(id self, SEL _cmd, id item, id query, NSError **err) {
    return orig_GULKeychainUtils_set(self, _cmd, item, GMSanitizeKeychainDict(query, NO), err);
}

static BOOL hook_GULKeychainUtils_remove(id self, SEL _cmd, id query, NSError **err) {
    return orig_GULKeychainUtils_remove(self, _cmd, GMSanitizeKeychainDict(query, NO), err);
}

static id hook_GULKeychainStorage_query(id self, SEL _cmd, id key, NSString *accessGroup) {
    return orig_GULKeychainStorage_query(self, _cmd, key,
                                         accessGroup != nil ? GMPreferredAccessGroup(accessGroup) : nil);
}

static int (*orig_FitbitStorage_add)(id, SEL, id, id *) = NULL;
static int (*orig_FitbitStorage_copy)(id, SEL, id, id *) = NULL;
static int (*orig_FitbitStorage_update)(id, SEL, id, id) = NULL;
static int (*orig_FitbitStorage_delete)(id, SEL, id) = NULL;

static int hook_FitbitStorage_add(id self, SEL _cmd, id query, id *result) {
    int st = orig_FitbitStorage_add(self, _cmd, GMSanitizeKeychainDict(query, NO), result);
    if (st == errSecMissingEntitlement) {
        st = orig_FitbitStorage_add(self, _cmd, GMSanitizeKeychainDict(query, YES), result);
    }
    return st;
}

static int hook_FitbitStorage_copy(id self, SEL _cmd, id query, id *result) {
    int st = orig_FitbitStorage_copy(self, _cmd, GMSanitizeKeychainDict(query, NO), result);
    if (st == errSecMissingEntitlement) {
        st = orig_FitbitStorage_copy(self, _cmd, GMSanitizeKeychainDict(query, YES), result);
    }
    return st;
}

static int hook_FitbitStorage_update(id self, SEL _cmd, id query, id value) {
    int st = orig_FitbitStorage_update(self, _cmd,
                                       GMSanitizeKeychainDict(query, NO),
                                       GMSanitizeKeychainDict(value, NO));
    if (st == errSecMissingEntitlement) {
        st = orig_FitbitStorage_update(self, _cmd,
                                       GMSanitizeKeychainDict(query, YES),
                                       GMSanitizeKeychainDict(value, YES));
    }
    return st;
}

static int hook_FitbitStorage_delete(id self, SEL _cmd, id query) {
    int st = orig_FitbitStorage_delete(self, _cmd, GMSanitizeKeychainDict(query, NO));
    if (st == errSecMissingEntitlement) {
        st = orig_FitbitStorage_delete(self, _cmd, GMSanitizeKeychainDict(query, YES));
    }
    return st;
}

static int (*orig_YTMXSDKKeychain_add)(id, SEL, id, id *) = NULL;
static int (*orig_YTMXSDKKeychain_copy)(id, SEL, id, id *) = NULL;
static int (*orig_YTMXSDKKeychain_update)(id, SEL, id, id) = NULL;
static int (*orig_YTMXSDKKeychain_delete)(id, SEL, id) = NULL;

static int hook_YTMXSDKKeychain_add(id self, SEL _cmd, id query, id *result) {
    int st = orig_YTMXSDKKeychain_add(self, _cmd, GMSanitizeKeychainDict(query, NO), result);
    if (st == errSecMissingEntitlement) {
        st = orig_YTMXSDKKeychain_add(self, _cmd, GMSanitizeKeychainDict(query, YES), result);
    }
    return st;
}

static int hook_YTMXSDKKeychain_copy(id self, SEL _cmd, id query, id *result) {
    int st = orig_YTMXSDKKeychain_copy(self, _cmd, GMSanitizeKeychainDict(query, NO), result);
    if (st == errSecMissingEntitlement) {
        st = orig_YTMXSDKKeychain_copy(self, _cmd, GMSanitizeKeychainDict(query, YES), result);
    }
    return st;
}

static int hook_YTMXSDKKeychain_update(id self, SEL _cmd, id query, id value) {
    int st = orig_YTMXSDKKeychain_update(self, _cmd,
                                         GMSanitizeKeychainDict(query, NO),
                                         GMSanitizeKeychainDict(value, NO));
    if (st == errSecMissingEntitlement) {
        st = orig_YTMXSDKKeychain_update(self, _cmd,
                                         GMSanitizeKeychainDict(query, YES),
                                         GMSanitizeKeychainDict(value, YES));
    }
    return st;
}

static int hook_YTMXSDKKeychain_delete(id self, SEL _cmd, id query) {
    int st = orig_YTMXSDKKeychain_delete(self, _cmd, GMSanitizeKeychainDict(query, NO));
    if (st == errSecMissingEntitlement) {
        st = orig_YTMXSDKKeychain_delete(self, _cmd, GMSanitizeKeychainDict(query, YES));
    }
    return st;
}

/* -------------------------------------------------------------------------- */
/* Constructor: Install All Verified Hooks                                    */
/* -------------------------------------------------------------------------- */

__attribute__((constructor))
static void GMMotoInitialize(void) {
    @autoreleasepool {
        gMotoLog = os_log_create("com.gmapsmoto.twowheeler", "hooks");

        /* Normalize any previously persisted foreign legalCountry in NSUserDefaults. */
        GMNormalizeLegalCountryDefaults([NSUserDefaults standardUserDefaults]);

        /* Layer 1: CoreTelephony, GMSCellularInfo, ULRCarrier */
        Class ctCarrier = objc_getClass("CTCarrier");
        GMReplaceInstanceMethod(ctCarrier, @selector(isoCountryCode), "@16@0:8",
                                (IMP)hook_CTCarrier_isoCountryCode, (IMP *)&orig_CTCarrier_isoCountryCode);
        GMReplaceInstanceMethod(ctCarrier, @selector(mobileCountryCode), "@16@0:8",
                                (IMP)hook_CTCarrier_mobileCountryCode, (IMP *)&orig_CTCarrier_mobileCountryCode);
        GMReplaceInstanceMethod(ctCarrier, @selector(mobileNetworkCode), "@16@0:8",
                                (IMP)hook_CTCarrier_mobileNetworkCode, (IMP *)&orig_CTCarrier_mobileNetworkCode);
        GMReplaceInstanceMethod(ctCarrier, @selector(carrierName), "@16@0:8",
                                (IMP)hook_CTCarrier_carrierName, (IMP *)&orig_CTCarrier_carrierName);

        Class cellularInfo = objc_getClass("GMSCellularInfo");
        GMReplaceInstanceMethod(cellularInfo, @selector(SIMCountryCode), "@16@0:8",
                                (IMP)hook_GMSCellularInfo_SIMCountryCode, (IMP *)&orig_GMSCellularInfo_SIMCountryCode);
        GMReplaceInstanceMethod(cellularInfo, @selector(mobileCarrierInfo), "@16@0:8",
                                (IMP)hook_GMSCellularInfo_mobileCarrierInfo, (IMP *)&orig_GMSCellularInfo_mobileCarrierInfo);

        Class ulrCarrier = objc_getClass("ULRCarrier");
        GMReplaceInstanceMethod(ulrCarrier, @selector(isoCountryCode), "@16@0:8",
                                (IMP)hook_ULRCarrier_isoCountryCode, (IMP *)&orig_ULRCarrier_isoCountryCode);
        GMReplaceInstanceMethod(ulrCarrier, @selector(mobileCountryCode), "@16@0:8",
                                (IMP)hook_ULRCarrier_mobileCountryCode, (IMP *)&orig_ULRCarrier_mobileCountryCode);
        GMReplaceInstanceMethod(ulrCarrier, @selector(mobileNetworkCode), "@16@0:8",
                                (IMP)hook_ULRCarrier_mobileNetworkCode, (IMP *)&orig_ULRCarrier_mobileNetworkCode);

        /* Layer 2: LegalCountry, DASH ClientProperties, gRPC ClientInformation */
        Class dashState = objc_getClass("GMSDASHClientState");
        GMReplaceInstanceMethod(dashState, @selector(initWithDefaults:), "@24@0:8@16",
                                (IMP)hook_GMSDASHClientState_initWithDefaults, (IMP *)&orig_GMSDASHClientState_initWithDefaults);
        GMReplaceInstanceMethod(dashState, @selector(legalCountry), "@16@0:8",
                                (IMP)hook_GMSDASHClientState_legalCountry, (IMP *)&orig_GMSDASHClientState_legalCountry);
        GMReplaceInstanceMethod(dashState, @selector(updateClientInformationWithState:), "v24@0:8@16",
                                (IMP)hook_GMSDASHClientState_updateClientInfo, (IMP *)&orig_GMSDASHClientState_updateClientInfo);
        GMReplaceInstanceMethod(dashState,
                                @selector(updateFromGMMClientPropertiesResponseProto:skipUserState:),
                                "v28@0:8@16B24",
                                (IMP)hook_GMSDASHClientState_updateResp2, (IMP *)&orig_GMSDASHClientState_updateResp2);
        GMReplaceInstanceMethod(dashState,
                                @selector(updateFromGMMClientPropertiesResponseProto:skipUserState:skipZwieback:),
                                "v32@0:8@16B24B28",
                                (IMP)hook_GMSDASHClientState_updateResp3, (IMP *)&orig_GMSDASHClientState_updateResp3);

        Class dashConn = objc_getClass("GMSDASHConnection");
        GMReplaceInstanceMethod(dashConn,
                                @selector(clientPropertiesProtoSuppressingUserState:requireAdSpamEssentialCookie:requirePhenotypeServerToken:dashConnectionContext:),
                                "@36@0:8B16B20B24@28",
                                (IMP)hook_GMSDASHConnection_clientProps, (IMP *)&orig_GMSDASHConnection_clientProps);
        GMReplaceInstanceMethod(dashConn, @selector(legalCountry), "@16@0:8",
                                (IMP)hook_GMSDASHConnection_legalCountry, (IMP *)&orig_GMSDASHConnection_legalCountry);

        Class hybridFetcher = objc_getClass("GMSHybridFetcher");
        GMReplaceInstanceMethod(hybridFetcher, @selector(clientInformation), "@16@0:8",
                                (IMP)hook_GMSHybridFetcher_clientInformation, (IMP *)&orig_GMSHybridFetcher_clientInformation);

        Class headerAttach = objc_getClass("GMSGMMClientHTTPHeaderAttachment");
        GMReplaceInstanceMethod(headerAttach, @selector(clientInformation), "@16@0:8",
                                (IMP)hook_GMSGMMClientHTTPHeaderAttachment_clientInformation,
                                (IMP *)&orig_GMSGMMClientHTTPHeaderAttachment_clientInformation);

        Class locProvider = objc_getClass("GMSLocalizationProvider");
        GMReplaceInstanceMethod(locProvider, @selector(legalCountry), "@16@0:8",
                                (IMP)hook_GMSLocalizationProvider_legalCountry, (IMP *)&orig_GMSLocalizationProvider_legalCountry);

        Class hybridGrpc = objc_getClass("GMSHybridGRPCService");
        GMReplaceInstanceMethod(hybridGrpc, @selector(legalCountry), "@16@0:8",
                                (IMP)hook_GMSHybridGRPCService_legalCountry, (IMP *)&orig_GMSHybridGRPCService_legalCountry);

        Class smcTileFetcher = objc_getClass("SMCTileFetcher");
        GMReplaceInstanceMethod(smcTileFetcher, @selector(currentLegalCountry), "@16@0:8",
                                (IMP)hook_SMCTileFetcher_currentLegalCountry, (IMP *)&orig_SMCTileFetcher_currentLegalCountry);

        /* Layer 3: ClientParameters, TwoWheelerParameters, EnableFeatures, Flags */
        Class clientParams = objc_getClass("GMSClientParameters");
        GMReplaceInstanceMethod(clientParams, @selector(updateParamGroup:), "B24@0:8@16",
                                (IMP)hook_GMSClientParameters_updateParamGroup, (IMP *)&orig_GMSClientParameters_updateParamGroup);
        GMReplaceInstanceMethod(clientParams, @selector(updateTypedParamGroup:), "B24@0:8@16",
                                (IMP)hook_GMSClientParameters_updateTypedParamGroup, (IMP *)&orig_GMSClientParameters_updateTypedParamGroup);
        GMReplaceInstanceMethod(clientParams, @selector(handleClientParametersResponse:), "v24@0:8@16",
                                (IMP)hook_GMSClientParameters_handleResp, (IMP *)&orig_GMSClientParameters_handleResp);
        GMReplaceInstanceMethod(clientParams, @selector(reloadSavedClientParameters), "@16@0:8",
                                (IMP)hook_GMSClientParameters_reloadSaved, (IMP *)&orig_GMSClientParameters_reloadSaved);
        GMReplaceInstanceMethod(clientParams, @selector(parametersDidFinishUpdating), "v16@0:8",
                                (IMP)hook_GMSClientParameters_paramsDidFinishUpdating,
                                (IMP *)&orig_GMSClientParameters_paramsDidFinishUpdating);

        Class appClientParams = objc_getClass("AZAppClientParameters");
        GMReplaceInstanceMethod(appClientParams, @selector(updateTypedParamGroup:), "B24@0:8@16",
                                (IMP)hook_AZAppClientParameters_updateTypedParamGroup,
                                (IMP *)&orig_AZAppClientParameters_updateTypedParamGroup);
        GMReplaceInstanceMethod(appClientParams, @selector(handleClientParametersResponse:), "v24@0:8@16",
                                (IMP)hook_AZAppClientParameters_handleResp, (IMP *)&orig_AZAppClientParameters_handleResp);

        Class paramsUpdater = objc_getClass("GMSClientParametersUpdater");
        GMReplaceInstanceMethod(paramsUpdater, @selector(updateWithTypedParameterGroupProto:), "B24@0:8@16",
                                (IMP)hook_GMSClientParametersUpdater_updateTyped, (IMP *)&orig_GMSClientParametersUpdater_updateTyped);

        Class flagDS = objc_getClass("GMSClientParametersFlagDataSource");
        GMReplaceInstanceMethod(flagDS, @selector(updateWithParameterGroupsMap:completionHandler:), "v32@0:8@16@?24",
                                (IMP)hook_GMSClientParametersFlagDataSource_updateMap,
                                (IMP *)&orig_GMSClientParametersFlagDataSource_updateMap);
        GMReplaceInstanceMethod(flagDS, @selector(getBoolValue:forKeyPath:), "B32@0:8^B16@24",
                                (IMP)hook_GMSClientParametersFlagDataSource_getBool,
                                (IMP *)&orig_GMSClientParametersFlagDataSource_getBool);

        Class twParams = objc_getClass("AZTwoWheelerParameters");
        GMReplaceInstanceMethod(twParams, @selector(updateParameterGroupWithProto:), "B24@0:8@16",
                                (IMP)hook_AZTwoWheelerParameters_updateProto, (IMP *)&orig_AZTwoWheelerParameters_updateProto);
        GMReplaceInstanceMethod(twParams, @selector(twoWheelerParameters), "@16@0:8",
                                (IMP)hook_AZTwoWheelerParameters_getter, (IMP *)&orig_AZTwoWheelerParameters_getter);

        Class efParams = objc_getClass("GMSEnableFeatureParameters");
        GMReplaceInstanceMethod(efParams, @selector(updateParameterGroupWithProto:), "B24@0:8@16",
                                (IMP)hook_GMSEnableFeatureParameters_updateProto, (IMP *)&orig_GMSEnableFeatureParameters_updateProto);
        GMReplaceInstanceMethod(efParams, @selector(enableFeatureParameters), "@16@0:8",
                                (IMP)hook_GMSEnableFeatureParameters_getter, (IMP *)&orig_GMSEnableFeatureParameters_getter);

        Class twFlags = objc_getClass("AZTwoWheelerFlags");
        GMReplaceInstanceMethod(twFlags, @selector(twoWheelerModeFlagOverride), "B16@0:8",
                                (IMP)hook_AZTwoWheelerFlags_override, (IMP *)&orig_AZTwoWheelerFlags_override);
        GMReplaceInstanceMethod(twFlags, @selector(twoWheelerModeFlag), "@16@0:8",
                                (IMP)hook_AZTwoWheelerFlags_modeFlag, (IMP *)&orig_AZTwoWheelerFlags_modeFlag);
        GMReplaceInstanceMethod(twFlags, @selector(twoWheelerModeStickyFlag), "@16@0:8",
                                (IMP)hook_AZTwoWheelerFlags_stickyFlag, (IMP *)&orig_AZTwoWheelerFlags_stickyFlag);
        GMReplaceInstanceMethod(twFlags, @selector(twoWheelerEnrouteFlag), "@16@0:8",
                                (IMP)hook_AZTwoWheelerFlags_enrouteFlag, (IMP *)&orig_AZTwoWheelerFlags_enrouteFlag);
        GMReplaceInstanceMethod(twFlags, @selector(twoWheelerCommuteFlag), "@16@0:8",
                                (IMP)hook_AZTwoWheelerFlags_commuteFlag, (IMP *)&orig_AZTwoWheelerFlags_commuteFlag);
        GMReplaceInstanceMethod(twFlags, @selector(twoWheelerPromosFlag), "@16@0:8",
                                (IMP)hook_AZTwoWheelerFlags_promosFlag, (IMP *)&orig_AZTwoWheelerFlags_promosFlag);

        Class boolFlag = objc_getClass("AZBoolExperimentFlag");
        GMReplaceInstanceMethod(boolFlag, @selector(isEnabled), "B16@0:8",
                                (IMP)hook_AZBoolExperimentFlag_isEnabled, (IMP *)&orig_AZBoolExperimentFlag_isEnabled);
        GMReplaceInstanceMethod(boolFlag, @selector(peekIsEnabled), "B16@0:8",
                                (IMP)hook_AZBoolExperimentFlag_peekIsEnabled, (IMP *)&orig_AZBoolExperimentFlag_peekIsEnabled);

        Class dirUtils = objc_getClass("AZDirectionsUtils");
        GMReplaceClassMethod(dirUtils, @selector(isTwoWheelerModeEnabled:), "B24@0:8@16",
                             (IMP)hook_AZDirectionsUtils_isTwoWheelerModeEnabled,
                             (IMP *)&orig_AZDirectionsUtils_isTwoWheelerModeEnabled);

        Class routeOptMgr = objc_getClass("AZDRouteOptionsSectionManager");
        GMReplaceInstanceMethod(routeOptMgr, @selector(shouldShowTwoWheelerRouteOptions), "B16@0:8",
                                (IMP)hook_AZDRouteOptionsSectionManager_shouldShowTwoWheeler,
                                (IMP *)&orig_AZDRouteOptionsSectionManager_shouldShowTwoWheeler);

        /* Layer 4: Directions UI Controls & Outgoing Directions Requests */
        Class tmCtrl = objc_getClass("AZTravelModeControl");
        GMReplaceInstanceMethod(tmCtrl, @selector(twoWheelerEnabled), "B16@0:8",
                                (IMP)hook_AZTravelModeControl_twoWheelerEnabled,
                                (IMP *)&orig_AZTravelModeControl_twoWheelerEnabled);
        GMReplaceInstanceMethod(tmCtrl, @selector(setBicyclingEnabled:twoWheelerEnabled:flightEnabled:taxiEnabled:),
                                "v32@0:8B16B20B24B28",
                                (IMP)hook_AZTravelModeControl_setModes, (IMP *)&orig_AZTravelModeControl_setModes);

        Class headerView = objc_getClass("AZDirectionsHeaderView");
        GMReplaceInstanceMethod(headerView, @selector(setBicyclingEnabled:twoWheelerEnabled:flightEnabled:taxiEnabled:),
                                "v32@0:8B16B20B24B28",
                                (IMP)hook_AZDirectionsHeaderView_setModes, (IMP *)&orig_AZDirectionsHeaderView_setModes);
        GMReplaceInstanceMethod(headerView,
                                @selector(travelModeControlForTravelMode:bicyclingEnabled:twoWheelerEnabled:flightEnabled:taxiEnabled:),
                                "@36@0:8i16B20B24B28B32",
                                (IMP)hook_AZDirectionsHeaderView_travelModeControlFor,
                                (IMP *)&orig_AZDirectionsHeaderView_travelModeControlFor);
        GMReplaceClassMethod(headerView,
                             @selector(headerViewWithFrame:directionsSearch:travelMode:bicyclingEnabled:twoWheelerEnabled:flightEnabled:clientParameters:userDefaults:isShowingInCardStack:taxiEnabled:fuseboxEnabled:clock:dependencies:),
                             "@116@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48i56B60B64B68@72@80B88B92B96@100@108",
                             (IMP)hook_AZDirectionsHeaderView_cls_search, (IMP *)&orig_AZDirectionsHeaderView_cls_search);
        GMReplaceClassMethod(headerView,
                             @selector(headerViewWithFrame:invalidSearch:travelMode:bicyclingEnabled:twoWheelerEnabled:flightEnabled:clientParameters:userDefaults:isShowingInCardStack:taxiEnabled:fuseboxEnabled:clock:dependencies:),
                             "@116@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48i56B60B64B68@72@80B88B92B96@100@108",
                             (IMP)hook_AZDirectionsHeaderView_cls_invalid, (IMP *)&orig_AZDirectionsHeaderView_cls_invalid);
        GMReplaceInstanceMethod(headerView,
                                @selector(initWithFrame:directionsSearch:travelMode:fuseboxEnabled:bicyclingEnabled:twoWheelerEnabled:flightEnabled:clientParameters:userDefaults:isShowingInCardStack:taxiEnabled:startPageMode:clock:dependencies:),
                                "@120@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48i56B60B64B68B72@76@84B92B96B100@104@112",
                                (IMP)hook_AZDirectionsHeaderView_init1, (IMP *)&orig_AZDirectionsHeaderView_init1);
        GMReplaceInstanceMethod(headerView,
                                @selector(initWithFrame:directionsSearch:travelMode:fuseboxEnabled:bicyclingEnabled:twoWheelerEnabled:flightEnabled:clientParameters:userDefaults:isShowingInCardStack:taxiEnabled:startPageMode:enableDrag:clock:dependencies:),
                                "@124@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48i56B60B64B68B72@76@84B92B96B100B104@108@116",
                                (IMP)hook_AZDirectionsHeaderView_init2, (IMP *)&orig_AZDirectionsHeaderView_init2);

        Class multiHeader = objc_getClass("AZMultiWaypointHeaderView");
        GMReplaceInstanceMethod(multiHeader,
                                @selector(travelModeControlForTravelMode:bicyclingEnabled:twoWheelerEnabled:flightEnabled:taxiEnabled:),
                                "@36@0:8i16B20B24B28B32",
                                (IMP)hook_AZMultiWaypointHeaderView_travelModeControlFor,
                                (IMP *)&orig_AZMultiWaypointHeaderView_travelModeControlFor);

        Class searchOpts = objc_getClass("GMSDSearchOptions");
        GMReplaceInstanceMethod(searchOpts, @selector(optionsProtoWithTravelMode:), "@20@0:8i16",
                                (IMP)hook_GMSDSearchOptions_optionsWithMode, (IMP *)&orig_GMSDSearchOptions_optionsWithMode);
        GMReplaceInstanceMethod(searchOpts, @selector(optionsProtoForDirectionsSearchWithTravelMode:), "@20@0:8i16",
                                (IMP)hook_GMSDSearchOptions_optionsForSearch, (IMP *)&orig_GMSDSearchOptions_optionsForSearch);
        GMReplaceInstanceMethod(searchOpts,
                                @selector(optionsProtoForRerouteWithTravelMode:rerouteToken:trafficReportHistoryToken:),
                                "@36@0:8i16@20@28",
                                (IMP)hook_GMSDSearchOptions_optionsForReroute, (IMP *)&orig_GMSDSearchOptions_optionsForReroute);
        GMReplaceInstanceMethod(searchOpts,
                                @selector(optionsProtoForTripUpdateWithTravelMode:tripUpdateToken:distanceFromStartOfServerRouteMeters:trafficReportHistoryToken:),
                                "@44@0:8i16@20d28@36",
                                (IMP)hook_GMSDSearchOptions_optionsForTripUpdate,
                                (IMP *)&orig_GMSDSearchOptions_optionsForTripUpdate);

        Class dirService = objc_getClass("DirectionsService");
        GMReplaceInstanceMethod(dirService, @selector(appendAdditionalInformationToRequest:), "v24@0:8@16",
                                (IMP)hook_DirectionsService_appendInfo, (IMP *)&orig_DirectionsService_appendInfo);
        GMReplaceInstanceMethod(dirService, @selector(appendAdditionalInformationToRequestForNav:), "v24@0:8@16",
                                (IMP)hook_DirectionsService_appendInfoNav, (IMP *)&orig_DirectionsService_appendInfoNav);

        Class azDirService = objc_getClass("AZDirectionsService");
        GMReplaceInstanceMethod(azDirService, @selector(appendAdditionalInformationToRequest:), "v24@0:8@16",
                                (IMP)hook_AZDirectionsService_appendInfo, (IMP *)&orig_AZDirectionsService_appendInfo);
        GMReplaceInstanceMethod(azDirService, @selector(appendAdditionalInformationToRequestForNav:), "v24@0:8@16",
                                (IMP)hook_AZDirectionsService_appendInfoNav, (IMP *)&orig_AZDirectionsService_appendInfoNav);

        Class hybridDir = objc_getClass("AZHybridDirectionsService");
        GMReplaceInstanceMethod(hybridDir, @selector(hybridDirectionsWithRequest:fetchMode:handlerQueue:handler:),
                                "@48@0:8@16Q24@32@?40",
                                (IMP)hook_AZHybridDirectionsService_hybrid, (IMP *)&orig_AZHybridDirectionsService_hybrid);

        Class gmsDirSvc = objc_getClass("GMSMobileMapsDirectionsService");
        GMReplaceInstanceMethod(gmsDirSvc, @selector(getDirectionsWithRequest:handler:), "v32@0:8@16@?24",
                                (IMP)hook_GMSMobileMapsDirectionsService_get, (IMP *)&orig_GMSMobileMapsDirectionsService_get);
        GMReplaceInstanceMethod(gmsDirSvc, @selector(RPCToGetDirectionsWithRequest:handler:), "@32@0:8@16@?24",
                                (IMP)hook_GMSMobileMapsDirectionsService_rpc, (IMP *)&orig_GMSMobileMapsDirectionsService_rpc);

        Class gmmDirSvc = objc_getClass("GMMMobileMapsDirectionsService");
        GMReplaceInstanceMethod(gmmDirSvc, @selector(getDirectionsWithRequest:handler:), "v32@0:8@16@?24",
                                (IMP)hook_GMMMobileMapsDirectionsService_get, (IMP *)&orig_GMMMobileMapsDirectionsService_get);
        GMReplaceInstanceMethod(gmmDirSvc, @selector(RPCToGetDirectionsWithRequest:handler:), "@32@0:8@16@?24",
                                (IMP)hook_GMMMobileMapsDirectionsService_rpc, (IMP *)&orig_GMMMobileMapsDirectionsService_rpc);
        GMReplaceInstanceMethod(gmmDirSvc, @selector(getDirectionsWithMessage:responseHandler:callOptions:), "@40@0:8@16@24@32",
                                (IMP)hook_GMMMobileMapsDirectionsService_msg, (IMP *)&orig_GMMMobileMapsDirectionsService_msg);

        Class rpcClient = objc_getClass("GMSRPCClient");
        GMReplaceInstanceMethod(rpcClient,
                                @selector(callServiceMethodWithDescription:request:options:completion:),
                                "v48@0:8r^{GMSRPCServiceMethodDescription=*^?**}16@24@32@?40",
                                (IMP)hook_GMSRPCClient_call, (IMP *)&orig_GMSRPCClient_call);

        /* Layer 5: Sideload Persistence (Own-Sandbox Keychain & App Group Fallback) */
        Class fileMgr = objc_getClass("NSFileManager");
        GMReplaceInstanceMethod(fileMgr, @selector(containerURLForSecurityApplicationGroupIdentifier:), "@24@0:8@16",
                                (IMP)hook_NSFileManager_containerURL, (IMP *)&orig_NSFileManager_containerURL);

        Class pccFileMgr = objc_getClass("PCCFileManagerProxyImpl");
        GMReplaceInstanceMethod(pccFileMgr, @selector(containerURLForSecurityApplicationGroupIdentifier:), "@24@0:8@16",
                                (IMP)hook_PCCFileManagerProxyImpl_containerURL,
                                (IMP *)&orig_PCCFileManagerProxyImpl_containerURL);

        Class userDefaults = objc_getClass("NSUserDefaults");
        GMReplaceInstanceMethod(userDefaults, @selector(initWithSuiteName:), "@24@0:8@16",
                                (IMP)hook_NSUserDefaults_initWithSuiteName,
                                (IMP *)&orig_NSUserDefaults_initWithSuiteName);

        Class ssoHelper = objc_getClass("SSOKeychainHelper");
        GMReplaceClassMethod(ssoHelper, @selector(usePrivateKeychain), "B16@0:8",
                             (IMP)hook_SSOKeychainHelper_usePrivate, (IMP *)&orig_SSOKeychainHelper_usePrivate);
        GMReplaceClassMethod(ssoHelper, @selector(setUsePrivateKeychain:), "v20@0:8B16",
                             (IMP)hook_SSOKeychainHelper_setUsePrivate, (IMP *)&orig_SSOKeychainHelper_setUsePrivate);
        GMReplaceClassMethod(ssoHelper, @selector(accessGroup), "@16@0:8",
                             (IMP)hook_SSOKeychainHelper_accessGroup, (IMP *)&orig_SSOKeychainHelper_accessGroup);
        GMReplaceClassMethod(ssoHelper, @selector(sharedAccessGroup), "@16@0:8",
                             (IMP)hook_SSOKeychainHelper_sharedAccessGroup,
                             (IMP *)&orig_SSOKeychainHelper_sharedAccessGroup);

        Class ssoConfig = objc_getClass("SSOConfiguration");
        GMReplaceInstanceMethod(ssoConfig, @selector(usePrivateKeychain), "B16@0:8",
                                (IMP)hook_SSOConfiguration_usePrivate, (IMP *)&orig_SSOConfiguration_usePrivate);
        GMReplaceInstanceMethod(ssoConfig, @selector(setUsePrivateKeychain:), "v20@0:8B16",
                                (IMP)hook_SSOConfiguration_setUsePrivate, (IMP *)&orig_SSOConfiguration_setUsePrivate);
        GMReplaceInstanceMethod(ssoConfig, @selector(applicationIdentifier), "@16@0:8",
                                (IMP)hook_SSOConfiguration_appIdentifier, (IMP *)&orig_SSOConfiguration_appIdentifier);
        GMReplaceInstanceMethod(ssoConfig, @selector(setApplicationIdentifier:), "v24@0:8@16",
                                (IMP)hook_SSOConfiguration_setAppIdentifier, (IMP *)&orig_SSOConfiguration_setAppIdentifier);
        GMReplaceInstanceMethod(ssoConfig, @selector(applicationScheme), "@16@0:8",
                                (IMP)hook_SSOConfiguration_appScheme, (IMP *)&orig_SSOConfiguration_appScheme);

        Class ssoSafari = objc_getClass("SSOSafariSignIn");
        GMReplaceInstanceMethod(ssoSafari, @selector(signInWithURL:presentationAnchor:completionHandler:),
                                "v40@0:8@16@24@?32",
                                (IMP)hook_SSOSafariSignIn_signIn, (IMP *)&orig_SSOSafariSignIn_signIn);

        Class mutReq = objc_getClass("NSMutableURLRequest");
        GMReplaceInstanceMethod(mutReq, @selector(setValue:forHTTPHeaderField:), "v32@0:8@16@24",
                                (IMP)hook_NSMutableURLRequest_setValue, (IMP *)&orig_NSMutableURLRequest_setValue);

        Class ssoCore = objc_getClass("SSOKeychainCore");
        GMReplaceClassMethod(ssoCore, @selector(secItemAdd:result:), "i32@0:8@16^@24",
                             (IMP)hook_SSOKeychainCore_add, (IMP *)&orig_SSOKeychainCore_add);
        GMReplaceClassMethod(ssoCore, @selector(secItemCopyMatching:result:), "i32@0:8@16^@24",
                             (IMP)hook_SSOKeychainCore_copy, (IMP *)&orig_SSOKeychainCore_copy);
        GMReplaceClassMethod(ssoCore, @selector(secItemUpdate:value:), "i32@0:8@16@24",
                             (IMP)hook_SSOKeychainCore_update, (IMP *)&orig_SSOKeychainCore_update);
        GMReplaceClassMethod(ssoCore, @selector(secItemDelete:), "i24@0:8@16",
                             (IMP)hook_SSOKeychainCore_delete, (IMP *)&orig_SSOKeychainCore_delete);

        Class folsomUtils = objc_getClass("SSOFolsomKeychainUtils");
        GMReplaceInstanceMethod(folsomUtils, @selector(sharedAccessGroup), "@16@0:8",
                                (IMP)hook_SSOFolsomKeychainUtils_sharedAccessGroup,
                                (IMP *)&orig_SSOFolsomKeychainUtils_sharedAccessGroup);
        GMReplaceInstanceMethod(folsomUtils, @selector(secItemAdd:result:), "i32@0:8@16^@24",
                                (IMP)hook_FolsomUtils_add, (IMP *)&orig_FolsomUtils_add);
        GMReplaceInstanceMethod(folsomUtils, @selector(secItemCopyMatching:result:), "i32@0:8@16^@24",
                                (IMP)hook_FolsomUtils_copy, (IMP *)&orig_FolsomUtils_copy);

        Class folsomSvc = objc_getClass("SSOFolsomKeychainServiceImpl");
        GMReplaceInstanceMethod(folsomSvc, @selector(secItemUpdate:value:), "i32@0:8@16@24",
                                (IMP)hook_FolsomSvc_update, (IMP *)&orig_FolsomSvc_update);
        GMReplaceInstanceMethod(folsomSvc, @selector(secItemDelete:), "i24@0:8@16",
                                (IMP)hook_FolsomSvc_delete, (IMP *)&orig_FolsomSvc_delete);

        Class ulrKeychain = objc_getClass("ULRKeychain");
        GMReplaceClassMethod(ulrKeychain, @selector(accessGroup), "@16@0:8",
                             (IMP)hook_ULRKeychain_accessGroup, (IMP *)&orig_ULRKeychain_accessGroup);
        GMReplaceClassMethod(ulrKeychain, @selector(appHasULRKeychainGroupAccess), "B16@0:8",
                             (IMP)hook_ULRKeychain_hasAccess, (IMP *)&orig_ULRKeychain_hasAccess);
        GMReplaceClassMethod(ulrKeychain, @selector(appMeetsKeychainConstraintsWithError:), "B24@0:8^@16",
                             (IMP)hook_ULRKeychain_meetsConstraints, (IMP *)&orig_ULRKeychain_meetsConstraints);

        Class gulUtils = objc_getClass("GULKeychainUtils");
        GMReplaceClassMethod(gulUtils, @selector(getItemWithQuery:error:), "@32@0:8@16^@24",
                             (IMP)hook_GULKeychainUtils_get, (IMP *)&orig_GULKeychainUtils_get);
        GMReplaceClassMethod(gulUtils, @selector(setItem:withQuery:error:), "B40@0:8@16@24^@32",
                             (IMP)hook_GULKeychainUtils_set, (IMP *)&orig_GULKeychainUtils_set);
        GMReplaceClassMethod(gulUtils, @selector(removeItemWithQuery:error:), "B32@0:8@16^@24",
                             (IMP)hook_GULKeychainUtils_remove, (IMP *)&orig_GULKeychainUtils_remove);

        Class gulStorage = objc_getClass("GULKeychainStorage");
        GMReplaceInstanceMethod(gulStorage, @selector(keychainQueryWithKey:accessGroup:), "@32@0:8@16@24",
                                (IMP)hook_GULKeychainStorage_query, (IMP *)&orig_GULKeychainStorage_query);

        Class fitbitStorage = objc_getClass("GMSNavigationInfoFitbitStorage");
        GMReplaceInstanceMethod(fitbitStorage, @selector(accessGroupWithSuffix:), "@24@0:8@16",
                                (IMP)hook_FitbitStorage_accessGroupWithSuffix,
                                (IMP *)&orig_FitbitStorage_accessGroupWithSuffix);
        GMReplaceInstanceMethod(fitbitStorage, @selector(secItemAdd:result:), "i32@0:8@16^@24",
                                (IMP)hook_FitbitStorage_add, (IMP *)&orig_FitbitStorage_add);
        GMReplaceInstanceMethod(fitbitStorage, @selector(secItemCopyMatching:result:), "i32@0:8@16^@24",
                                (IMP)hook_FitbitStorage_copy, (IMP *)&orig_FitbitStorage_copy);
        GMReplaceInstanceMethod(fitbitStorage, @selector(secItemUpdate:value:), "i32@0:8@16@24",
                                (IMP)hook_FitbitStorage_update, (IMP *)&orig_FitbitStorage_update);
        GMReplaceInstanceMethod(fitbitStorage, @selector(secItemDelete:), "i24@0:8@16",
                                (IMP)hook_FitbitStorage_delete, (IMP *)&orig_FitbitStorage_delete);

        Class ytmxKeychain = objc_getClass("YTMXSDKKeychain");
        GMReplaceInstanceMethod(ytmxKeychain, @selector(accessGroupWithSuffix:), "@24@0:8@16",
                                (IMP)hook_YTMXSDKKeychain_accessGroupWithSuffix,
                                (IMP *)&orig_YTMXSDKKeychain_accessGroupWithSuffix);
        GMReplaceInstanceMethod(ytmxKeychain, @selector(secItemAdd:result:), "i32@0:8@16^@24",
                                (IMP)hook_YTMXSDKKeychain_add, (IMP *)&orig_YTMXSDKKeychain_add);
        GMReplaceInstanceMethod(ytmxKeychain, @selector(secItemCopyMatching:result:), "i32@0:8@16^@24",
                                (IMP)hook_YTMXSDKKeychain_copy, (IMP *)&orig_YTMXSDKKeychain_copy);
        GMReplaceInstanceMethod(ytmxKeychain, @selector(secItemUpdate:value:), "i32@0:8@16@24",
                                (IMP)hook_YTMXSDKKeychain_update, (IMP *)&orig_YTMXSDKKeychain_update);
        GMReplaceInstanceMethod(ytmxKeychain, @selector(secItemDelete:), "i24@0:8@16",
                                (IMP)hook_YTMXSDKKeychain_delete, (IMP *)&orig_YTMXSDKKeychain_delete);

        Class gnpTink = objc_getClass("GNPTINKUtils");
        GMReplaceClassMethod(gnpTink, @selector(prefixedAccessGroup:), "@24@0:8@16",
                             (IMP)hook_GNPTINKUtils_prefixedAccessGroup,
                             (IMP *)&orig_GNPTINKUtils_prefixedAccessGroup);

        Class chmConfig = objc_getClass("CHMConfiguration");
        GMReplaceInstanceMethod(chmConfig, @selector(keychainAccessGroup), "@16@0:8",
                                (IMP)hook_CHMConfiguration_keychainAccessGroup,
                                (IMP *)&orig_CHMConfiguration_keychainAccessGroup);

        Class chmEnc = objc_getClass("CHMEncryption");
        GMReplaceInstanceMethod(chmEnc, @selector(accessGroup), "@16@0:8",
                                (IMP)hook_CHMEncryption_accessGroup, (IMP *)&orig_CHMEncryption_accessGroup);

        Class gnpEnc = objc_getClass("GNPEncryptionConfiguration");
        GMReplaceInstanceMethod(gnpEnc, @selector(keychainAccessGroup), "@16@0:8",
                                (IMP)hook_GNPEncryptionConfig_keychainAccessGroup,
                                (IMP *)&orig_GNPEncryptionConfig_keychainAccessGroup);

        GMLiquidGlassUIInstall();

        os_log_info(gMotoLog, "GMapsMoto loaded: installed %d core hooks + Apple HIG Liquid Glass UI",
                    atomic_load(&gMotoInstalledHooks));
    }
}
