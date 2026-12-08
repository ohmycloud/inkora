#!/usr/bin/env python3
"""Regenerate the two implemented UIKit targets; no SDK, signing or network work."""
from pathlib import Path
import plistlib

ROOT = Path(__file__).resolve().parent.parent


def main():
    objects = {}
    def add(isa, **values):
        key = f"{len(objects) + 1:024X}"
        objects[key] = dict(isa=isa, **values)
        return key
    def file(path, kind, tree="SOURCE_ROOT"):
        return add("PBXFileReference", path=path, lastKnownFileType=kind, sourceTree=tree)
    def phase(isa, files, **values):
        return add(isa, buildActionMask=2147483647, files=files, runOnlyForDeploymentPostprocessing=0, **values)
    def built(ref, **values):
        return add("PBXBuildFile", fileRef=ref, **values)
    def configs(settings):
        values = []
        for name in ("Debug", "Release"):
            specific = dict(settings, GCC_OPTIMIZATION_LEVEL="0" if name == "Debug" else "s")
            values.append(add("XCBuildConfiguration", name=name, buildSettings=specific))
        return add("XCConfigurationList", buildConfigurations=values, defaultConfigurationIsVisible=0, defaultConfigurationName="Debug")
    app_source = file("App/main.m", "sourcecode.c.objc")
    keyboard_source = file("Keyboard/IKKeyboardViewController.m", "sourcecode.c.objc")
    shared_source = file("Shared/IKMobile.m", "sourcecode.c.objc")
    shared_header = file("Shared/IKMobile.h", "sourcecode.c.h")
    app_info = file("App/Info.plist", "text.plist.xml")
    keyboard_info = file("Keyboard/Info.plist", "text.plist.xml")
    bootstrap = file("$(INKORA_RESOURCES)/Bootstrap", "folder", "<absolute>")
    notices = file("$(INKORA_RESOURCES)/Notices", "folder", "<absolute>")
    app_product = file("Inkora.app", "wrapper.application", "BUILT_PRODUCTS_DIR")
    keyboard_product = file("InkoraKeyboard.appex", "wrapper.app-extension", "BUILT_PRODUCTS_DIR")
    products = add("PBXGroup", name="Products", children=[app_product, keyboard_product], sourceTree="<group>")
    group = add("PBXGroup", children=[app_source, keyboard_source, shared_source, shared_header, app_info, keyboard_info, bootstrap, notices, products], sourceTree="<group>")
    common = dict(CLANG_ENABLE_OBJC_ARC="YES", CLANG_ENABLE_MODULES="YES", GCC_C_LANGUAGE_STANDARD="gnu11",
        IPHONEOS_DEPLOYMENT_TARGET="17.0", TARGETED_DEVICE_FAMILY="1,2", ARCHS="arm64", SDKROOT="iphoneos",
        SUPPORTED_PLATFORMS="iphoneos iphonesimulator", SUPPORTS_MACCATALYST="NO", GCC_TREAT_WARNINGS_AS_ERRORS="YES",
        GCC_WARN_UNUSED_VARIABLE="YES", GCC_WARN_UNUSED_FUNCTION="YES", ENABLE_USER_SCRIPT_SANDBOXING="YES",
        DEAD_CODE_STRIPPING="YES", CODE_SIGN_STYLE="Automatic", GENERATE_INFOPLIST_FILE="NO")
    common["INKORA_RESOURCES"] = "$(SRCROOT)/../zig-out/ios-resources-$(PLATFORM_NAME)/Content"
    common["INKORA_APP_BUNDLE_ID"] = "dev.inkora.ios"
    common["INKORA_KEYBOARD_BUNDLE_ID"] = "$(INKORA_APP_BUNDLE_ID).keyboard"
    project_configs = configs(common)
    app_configs = configs(dict(PRODUCT_BUNDLE_IDENTIFIER="$(INKORA_APP_BUNDLE_ID)", PRODUCT_NAME="Inkora", INFOPLIST_FILE="App/Info.plist",
                              OTHER_LDFLAGS=["$(inherited)", "-framework", "UIKit", "-framework", "Foundation"]))
    keyboard_configs = configs(dict(PRODUCT_BUNDLE_IDENTIFIER="$(INKORA_KEYBOARD_BUNDLE_ID)", PRODUCT_NAME="InkoraKeyboard",
        INFOPLIST_FILE="Keyboard/Info.plist", APPLICATION_EXTENSION_API_ONLY="YES", SKIP_INSTALL="YES",
        HEADER_SEARCH_PATHS=["$(SRCROOT)/../include", "$(SRCROOT)/Shared"],
        INKORA_NATIVE_PREFIX="$(SRCROOT)/../zig-out/ios-rime-$(PLATFORM_NAME)",
        INKORA_CORE_PREFIX="$(SRCROOT)/../zig-out/ios-core-$(PLATFORM_NAME)",
        LIBRARY_SEARCH_PATHS=["$(INKORA_NATIVE_PREFIX)/lib", "$(INKORA_CORE_PREFIX)/lib"],
        OTHER_LDFLAGS=["$(inherited)", "-force_load", "$(INKORA_NATIVE_PREFIX)/lib/librime.a", "-linkora_mobile",
            "-lyaml-cpp", "-lleveldb", "-lmarisa", "-lopencc", "-lc++", "-framework", "UIKit", "-framework", "Foundation"]))
    keyboard = add("PBXNativeTarget", name="InkoraKeyboard", productName="InkoraKeyboard", productReference=keyboard_product,
        productType="com.apple.product-type.app-extension", buildConfigurationList=keyboard_configs,
        buildPhases=[phase("PBXSourcesBuildPhase", [built(keyboard_source), built(shared_source)]),
                     phase("PBXFrameworksBuildPhase", []), phase("PBXResourcesBuildPhase", [built(bootstrap), built(notices)])],
        buildRules=[], dependencies=[])
    project = add("PBXProject")
    proxy = add("PBXContainerItemProxy", containerPortal=project, proxyType=1, remoteGlobalIDString=keyboard, remoteInfo="InkoraKeyboard")
    dependency = add("PBXTargetDependency", target=keyboard, targetProxy=proxy)
    app = add("PBXNativeTarget", name="Inkora", productName="Inkora", productReference=app_product,
        productType="com.apple.product-type.application", buildConfigurationList=app_configs,
        buildPhases=[phase("PBXSourcesBuildPhase", [built(app_source)]), phase("PBXFrameworksBuildPhase", []),
                     phase("PBXResourcesBuildPhase", [built(notices)]),
                     phase("PBXCopyFilesBuildPhase", [built(keyboard_product, settings={"ATTRIBUTES": ["RemoveHeadersOnCopy", "CodeSignOnCopy"]})],
                           dstPath="", dstSubfolderSpec=13, name="Embed Keyboard")], buildRules=[], dependencies=[dependency])
    objects[project].update(attributes={"BuildIndependentTargetsInParallel": "YES", "LastUpgradeCheck": "2720"},
        buildConfigurationList=project_configs, compatibilityVersion="Xcode 14.0", developmentRegion="en",
        knownRegions=["en", "Base"], mainGroup=group, productRefGroup=products, projectDirPath="", projectRoot="", targets=[app, keyboard])
    directory = ROOT / "ios/Inkora.xcodeproj"
    directory.mkdir(exist_ok=True)
    (directory / "project.pbxproj").write_bytes(plistlib.dumps(dict(archiveVersion="1", classes={}, objectVersion="56", objects=objects, rootObject=project), sort_keys=False))
    schemes = directory / "xcshareddata/xcschemes"
    schemes.mkdir(parents=True, exist_ok=True)
    reference = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app}" BuildableName="Inkora.app" BlueprintName="Inkora" ReferencedContainer="container:Inkora.xcodeproj"/>'
    (schemes / "Inkora.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2720" version="1.3">
 <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
  <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{reference}</BuildActionEntry>
 </BuildActionEntries></BuildAction>
 <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="NO"><BuildableProductRunnable runnableDebuggingMode="0">{reference}</BuildableProductRunnable></LaunchAction>
 <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{reference}</BuildableProductRunnable></ProfileAction>
 <AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')


if __name__ == "__main__":
    main()
