# gmaps-twowheeler-ios (`GMapsMoto.dylib`)

Standalone Objective-C arm64 dylib patch for **Google Maps iOS (`26.38.1`)** that restores **Vietnam Two-Wheeler (Motorcycle)** routing on carrier-locked iPhones (iPhone Lock using SIM interposers / ICCID / TMSI / QPE).

Zero third-party hook framework dependencies (no CydiaSubstrate / ElleKit required) — works on both jailed sideloaded installs (TrollStore, ESign, LiveContainer, Sideloadly, AltStore) and jailbroken devices.

## Why Two-Wheeler Routing Breaks on Carrier-Locked iPhones

On carrier-locked iPhones in Vietnam, SIM interposers report a foreign carrier's IMSI/MCC/MNC (for example US `310` / `us` or Japan `440` / `jp`), or iOS 16.4+ redacts `CTCarrier` to `--` / `65535`. Google Maps feeds this carrier metadata into DASH `GMMClientPropertiesRequestProto` and gRPC `GMMClientInformation` (`X-Gmm-Client-bin`), causing the server to assign a non-two-wheeler `legalCountry`, persist it under `kGMSMapsUserClientLegalCountry`, and cache `showTwoWheelerMode = NO` / `twoWheelerFeatures = NO` in `GMSClientParameters`.

## Patch Architecture (6 Layers, 214 Verified Hooks + Native SwiftUI Liquid Glass HUD)

Every Google Maps hook validates the exact Objective-C method type encoding at load time before swizzling, and the hook units are compiled with `-fno-objc-arc` to preserve exact ownership semantics across `init...` and `copy` methods.

1. **Carrier & SIM Layer**
   - Hooks `CTCarrier`, `GMSCellularInfo`, and `ULRCarrier`.
   - Normalizes foreign or redacted carrier metadata (`US`, `JP`, `--`, `65535`) to Vietnam (`vn`, MCC `452`, MNC `04`), while preserving existing valid Vietnam MNCs when MCC is already `452`.
2. **Legal Country & Client Properties Layer**
   - Hooks `GMSDASHClientState`, `GMSDASHConnection`, `GMSHybridFetcher`, `GMSGMMClientHTTPHeaderAttachment`, `GMSLocalizationProvider`, `GMSHybridGRPCService`, and `SMCTileFetcher`.
   - Cleans stale foreign `kGMSMapsUserClientLegalCountry` in `NSUserDefaults` on load and keeps DASH `GMMClientPropertiesRequestProto`, server responses (`newLegalCountry`), and gRPC `GMMClientInformation` aligned to `VN`.
3. **ClientParameters & Experiment Flags Layer**
   - Hooks `GMSClientParameters`, `AZAppClientParameters`, `GMSClientParametersUpdater`, `GMSClientParametersFlagDataSource`, `AZTwoWheelerParameters`, `GMSEnableFeatureParameters`, `AZTwoWheelerFlags`, `AZBoolExperimentFlag`, `AZDirectionsUtils`, and `AZDRouteOptionsSectionManager`.
   - Forces `showTwoWheelerMode`, `stickyEnableTwoWheelerMode`, `enableTwoWheelerEnroute`, `enableTwoWheelerCommute`, `enableModePromos`, and `twoWheelerFeatures` on both fresh and disk-cached parameter groups, and triggers a one-shot `refetchClientParameters` if stale foreign `legalCountry` was detected.
4. **Directions UI & Outgoing Request Layer**
   - Hooks `AZTravelModeControl`, `AZDirectionsHeaderView`, and `AZMultiWaypointHeaderView` so `twoWheelerEnabled` remains `YES`.
   - Hooks `GMSDSearchOptions`, `DirectionsService`, `AZDirectionsService`, `AZHybridDirectionsService`, `GMSMobileMapsDirectionsService`, `GMMMobileMapsDirectionsService`, and `GMSRPCClient` so outgoing directions requests always set `GMTTDTravelModeOptions.enableTwoWheeler = YES`.
5. **Sideload Persistence Layer (Sign-In & Search History Retention)**
   - Prevents automatic sign-out and wiped search history on sideloaded installs signed without Google's shared `com.google.common.SSO` / `com.google.common.ULR` / `com.google.common.folsom` Keychain access groups or `group.com.google.Maps` / `group.com.google.common` App Group entitlements.
   - Dynamically probes the running app's own granted Keychain access group, enables `SSOConfiguration` / `SSOKeychainHelper` `usePrivateKeychain`, sanitizes shared Keychain queries in `SSOKeychainCore`, `SSOFolsomKeychainUtils`, `SSOFolsomKeychainServiceImpl`, `ULRKeychain`, `GULKeychainUtils`, `GULKeychainStorage`, `GMSNavigationInfoFitbitStorage`, `YTMXSDKKeychain`, `GNPTINKUtils`, `CHM*`, and `GNPEncryptionConfiguration` (with `-34018` fallback and isolated `.restricted` SSO tagging).
   - Redirects unentitled `NSFileManager` / `PCCFileManagerProxyImpl` App Group containers to `<AppSandbox>/Library/Application Support/GMMotoAppGroups/<groupID>/` and unentitled `NSUserDefaults -initWithSuiteName:` App Group suites to the app's own persistent preferences domain.
6. **Apple HIG iOS 26/27 Liquid Glass UI, SF Symbols & Spring Motion Layer**
   - Opts `Info.plist` into native iOS 26/27 Liquid Glass (`UIDesignRequiresCompatibility = false`) and enables internal `M3CLiquidGlass` / `GRWStyle` / `GNPPhenotypeFlagServiceImpl` glass paths.
   - Rebuilds sheets, grabbers, collection cells, grouped inset cards, search bars, single-layer category chips (exact `visibleAreaInsets`, `MDCShapeMediator` cleared), Apple Maps vertical circular icon badges, circular interactive floating map FABs (`MDCFloatingButton`, `M3CButton`, `GDSCircularFloatingButton`, `GDSRectangularFloatingButton`, `AZFABController`), Apple HIG placesheet & route action pills (`systemBlue` primary, `systemGreen` Start/Go, translucent blue secondary, `systemRed` Exit), segmented Liquid Glass travel mode switcher (`MDCTabBarView` + `AZTravelModeControl` with sliding glass pill), compact 2-tab floating Liquid Glass bottom bar (Contribute tab removed, `QTMButton` opaque backing stripped), active turn-by-turn navigation top maneuver banner / right circular controls / detached bottom ETA tray (`GMSNavHeader*`, `GMSNavFooter*`, `GMSNFooterControlsView`, `AZNavRoundOverlayButton`), and Account/Search screens using native `UIGlassEffect` (with iOS 16–25 fallback) and authentic Apple Maps SF Symbols while leaving the live Google Map canvas untouched.

## Repository Layout

```text
.
├── src/
│   ├── GMMotoPolicy.h       # Pure C carrier, country, keychain & app-group policy
│   ├── GMMotoPolicy.c       # Pure C policy implementation
│   ├── GMMotoHooks.m        # Layers 1-5 Objective-C runtime hooks (-fno-objc-arc)
│   ├── GMLiquidGlassMath.h  # Pure C sheet morphing, color & spring duration math
│   ├── GMLiquidGlassMath.c  # Pure C Liquid Glass math implementation
│   ├── GMLiquidGlassUI.h    # Layer 6 Apple HIG Liquid Glass UI entry point
│   ├── GMLiquidGlassUI.m    # Layer 6 native UIGlassEffect UI & motion hooks
│   └── GMAppleMapsHUD.swift # Native SwiftUI iOS 26/27 Liquid Glass Apple Maps HUD
├── tests/
│   └── GMMotoPolicyTests.c  # Host unit tests (7 suites: policy + Liquid Glass math)
├── scripts/
│   ├── build.sh             # Runs unit tests and compiles signed arm64 GMapsMoto.dylib
│   ├── package.py           # Injects LC_LOAD_DYLIB & opts Info.plist into Liquid Glass
│   ├── xcode_inject.sh      # Xcode build phase: caches base maps.app & injects GMapsMoto.dylib
│   └── deploy_device.sh     # One-command Xcode build + direct install to paired iPhone
├── xcode/
│   ├── GMapsMoto.xcodeproj  # Open in Xcode and press Run (Cmd+R) to build & install on iPhone
│   ├── Base.xcconfig        # Shared Xcode build settings (includes Local.xcconfig if present)
│   ├── Local.xcconfig.example # Template for local Team ID, Bundle ID, and decrypted IPA path
│   └── StubMain.m           # Minimal entry point replaced at build time by patched maps.app
├── LICENSE
└── README.md
```

## Build & Inject

Requires macOS with Xcode Command Line Tools (`iphoneos` SDK) and a user-supplied decrypted Google Maps IPA (`MinimumOSVersion >= 16.0`).

### Option 1: Direct Build & Install via Xcode (No IPA Transfer to iPhone)

Recommended for fast iteration — extracts the decrypted IPA once into `.cache/`, incrementally rebuilds `GMapsMoto.dylib` in ~1s, signs with your Xcode Team, and installs directly over USB or Wi-Fi without storing 170+ MB IPAs on the phone:

```bash
# 1. Copy the local config template and set your Team ID, Bundle ID, and IPA path
cp xcode/Local.xcconfig.example xcode/Local.xcconfig

# 2a. Open in Xcode, select your iPhone, and press Run (Cmd+R)
open xcode/GMapsMoto.xcodeproj

# 2b. Or build & install from the terminal in one command
./scripts/deploy_device.sh --launch
```

### Option 2: Build Standalone `.dylib` & Patched `.ipa`

```bash
# 1. Run unit tests and compile dist/GMapsMoto.dylib
./scripts/build.sh

# 2. Inject into your decrypted Google Maps IPA
python3 ./scripts/package.py --ipa /path/to/GoogleMaps-decrypted.ipa
```

Sign and install the generated IPA (`dist/GoogleMaps-TwoWheeler-VN.ipa`) with your preferred sideloading tool. For best results when migrating from an existing install, remove the previous Google Maps app first so stale tile/parameter caches are cleared, and disable foreign VPNs when routing in Vietnam.

## License

MIT — see [LICENSE](LICENSE).
