#!/usr/bin/env python3
"""Writes ios/Beock.xcodeproj (project.pbxproj + shared scheme).

Uses Xcode 16+ synchronized folders, so Swift files added under Beock/, BeockWatch/,
BeockWidgets/ or BeockShared/ (compiled into both the app and the widget extension) are picked
up without regenerating. Object IDs are md5-derived, so output is deterministic. Re-run after
changing targets or build settings here: `python3 ios/scripts/generate_project.py`.
"""
import hashlib
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROJ = os.path.join(ROOT, "Beock.xcodeproj")


def oid(name: str) -> str:
    return hashlib.md5(name.encode()).hexdigest()[:24].upper()


def q(value: str) -> str:
    """Quote a pbxproj string when needed."""
    if value and all(c.isalnum() or c in "._/" for c in value):
        return value
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def render(value, indent=2) -> str:
    pad = "\t" * indent
    if isinstance(value, dict):
        inner = "".join(f"{pad}\t{q(k)} = {render(v, indent + 1)};\n" for k, v in value.items())
        return "{\n" + inner + pad + "}"
    if isinstance(value, list):
        inner = "".join(f"{pad}\t{render(v, indent + 1)},\n" for v in value)
        return "(\n" + inner + pad + ")"
    return q(str(value))


IDS = {k: oid(k) for k in [
    "project", "mainGroup", "productsGroup", "beockGroup", "watchGroup", "widgetGroup", "sharedGroup",
    "beockApp", "watchApp", "widgetAppex",
    "beockTarget", "watchTarget", "widgetTarget",
    "widgetSources", "widgetFrameworks", "widgetResources",
    "widgetEmbedBuildFile", "widgetDependency", "widgetProxy", "beockEmbedExtensions",
    "widgetDebug", "widgetRelease", "widgetConfigList",
    "beockSources", "beockFrameworks", "beockResources", "beockEmbed",
    "watchSources", "watchFrameworks", "watchResources",
    "watchEmbedBuildFile", "watchDependency", "watchProxy",
    "pkgRef", "beockPkgDep", "watchPkgDep", "beockPkgBuildFile", "watchPkgBuildFile",
    "projDebug", "projRelease", "projConfigList",
    "beockDebug", "beockRelease", "beockConfigList",
    "watchDebug", "watchRelease", "watchConfigList",
]}

COMMON = {
    "CODE_SIGN_STYLE": "Automatic",
    "DEVELOPMENT_TEAM": "CBL6R6SP6A",
    "CURRENT_PROJECT_VERSION": "1",
    "MARKETING_VERSION": "0.1",
    "GENERATE_INFOPLIST_FILE": "YES",
    "SWIFT_VERSION": "6.0",
    "SWIFT_DEFAULT_ACTOR_ISOLATION": "MainActor",
    "SWIFT_APPROACHABLE_CONCURRENCY": "YES",
    "SWIFT_EMIT_LOC_STRINGS": "YES",
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    "ENABLE_PREVIEWS": "YES",
    "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
}

BEOCK_SETTINGS = {
    **COMMON,
    "PRODUCT_NAME": "Beock",
    "PRODUCT_BUNDLE_IDENTIFIER": "app.beock",
    "INFOPLIST_FILE": "Config/Beock-Info.plist",
    "CODE_SIGN_ENTITLEMENTS": "Config/Beock.entitlements",
    "INFOPLIST_KEY_CFBundleDisplayName": "Beock",
    "INFOPLIST_KEY_UIApplicationSceneManifest_Generation": "YES",
    "INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents": "YES",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations": "UIInterfaceOrientationPortrait",
    "INFOPLIST_KEY_NSSupportsLiveActivities": "YES",
    "IPHONEOS_DEPLOYMENT_TARGET": "26.0",
    "SDKROOT": "iphoneos",
    "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
    "TARGETED_DEVICE_FAMILY": "1",
}

# Widget extension: the workout Live Activity (Lock Screen + Dynamic Island).
WIDGET_SETTINGS = {
    **COMMON,
    "PRODUCT_NAME": "BeockWidgets",
    "PRODUCT_BUNDLE_IDENTIFIER": "app.beock.widgets",
    "INFOPLIST_FILE": "Config/BeockWidgets-Info.plist",
    "INFOPLIST_KEY_CFBundleDisplayName": "Beock",
    "APPLICATION_EXTENSION_API_ONLY": "YES",
    "SKIP_INSTALL": "YES",
    "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks", "@executable_path/../../Frameworks"],
    "IPHONEOS_DEPLOYMENT_TARGET": "26.0",
    "SDKROOT": "iphoneos",
    "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
    "TARGETED_DEVICE_FAMILY": "1",
}

WATCH_SETTINGS = {
    **COMMON,
    "PRODUCT_NAME": "BeockWatch",
    "PRODUCT_BUNDLE_IDENTIFIER": "app.beock.watchkitapp",
    "INFOPLIST_FILE": "Config/BeockWatch-Info.plist",
    "CODE_SIGN_ENTITLEMENTS": "Config/BeockWatch.entitlements",
    "INFOPLIST_KEY_CFBundleDisplayName": "Beock",
    "INFOPLIST_KEY_WKApplication": "YES",
    "INFOPLIST_KEY_WKCompanionAppBundleIdentifier": "app.beock",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations": "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown",
    "SKIP_INSTALL": "YES",
    "SDKROOT": "watchos",
    "SUPPORTED_PLATFORMS": "watchos watchsimulator",
    "TARGETED_DEVICE_FAMILY": "4",
    "WATCHOS_DEPLOYMENT_TARGET": "10.6",
}

PROJECT_DEBUG = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "COPY_PHASE_STRIP": "NO",
    "DEBUG_INFORMATION_FORMAT": "dwarf",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "ENABLE_TESTABILITY": "YES",
    "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
    "GCC_OPTIMIZATION_LEVEL": "0",
    "GCC_PREPROCESSOR_DEFINITIONS": ["DEBUG=1", "$(inherited)"],
    "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
    "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
    "ONLY_ACTIVE_ARCH": "YES",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG $(inherited)",
    "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
}

PROJECT_RELEASE = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "COPY_PHASE_STRIP": "NO",
    "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
    "ENABLE_NS_ASSERTIONS": "NO",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
    "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
    "MTL_ENABLE_DEBUG_INFO": "NO",
    "SWIFT_COMPILATION_MODE": "wholemodule",
    "VALIDATE_PRODUCT": "YES",
}


def objects() -> dict:
    i = IDS
    o = {}
    o[i["project"]] = {
        "isa": "PBXProject",
        "attributes": {
            "BuildIndependentTargetsInParallel": "1",
            "LastSwiftUpdateCheck": "2700",
            "LastUpgradeCheck": "2700",
            "TargetAttributes": {
                i["beockTarget"]: {"CreatedOnToolsVersion": "27.3"},
                i["watchTarget"]: {"CreatedOnToolsVersion": "27.3"},
                i["widgetTarget"]: {"CreatedOnToolsVersion": "27.3"},
            },
        },
        "buildConfigurationList": i["projConfigList"],
        "developmentRegion": "en",
        "hasScannedForEncodings": "0",
        "knownRegions": ["en", "Base"],
        "mainGroup": i["mainGroup"],
        "minimizedProjectReferenceProxies": "1",
        "packageReferences": [i["pkgRef"]],
        "preferredProjectObjectVersion": "77",
        "productRefGroup": i["productsGroup"],
        "projectDirPath": "",
        "projectRoot": "",
        "targets": [i["beockTarget"], i["watchTarget"], i["widgetTarget"]],
    }
    o[i["mainGroup"]] = {
        "isa": "PBXGroup",
        "children": [i["beockGroup"], i["watchGroup"], i["widgetGroup"], i["sharedGroup"], i["productsGroup"]],
        "sourceTree": "<group>",
    }
    o[i["productsGroup"]] = {
        "isa": "PBXGroup",
        "children": [i["beockApp"], i["watchApp"], i["widgetAppex"]],
        "name": "Products",
        "sourceTree": "<group>",
    }
    for key, path in [("beockGroup", "Beock"), ("watchGroup", "BeockWatch"), ("widgetGroup", "BeockWidgets"), ("sharedGroup", "BeockShared")]:
        o[i[key]] = {"isa": "PBXFileSystemSynchronizedRootGroup", "path": path, "sourceTree": "<group>"}
    o[i["beockApp"]] = {
        "isa": "PBXFileReference", "explicitFileType": "wrapper.application", "includeInIndex": "0",
        "path": "Beock.app", "sourceTree": "BUILT_PRODUCTS_DIR",
    }
    o[i["watchApp"]] = {
        "isa": "PBXFileReference", "explicitFileType": "wrapper.application", "includeInIndex": "0",
        "path": "BeockWatch.app", "sourceTree": "BUILT_PRODUCTS_DIR",
    }
    o[i["widgetAppex"]] = {
        "isa": "PBXFileReference", "explicitFileType": "wrapper.app-extension", "includeInIndex": "0",
        "path": "BeockWidgets.appex", "sourceTree": "BUILT_PRODUCTS_DIR",
    }

    # Package
    o[i["pkgRef"]] = {"isa": "XCLocalSwiftPackageReference", "relativePath": "BeockKit"}
    for dep, bf in [("beockPkgDep", "beockPkgBuildFile"), ("watchPkgDep", "watchPkgBuildFile")]:
        o[i[dep]] = {"isa": "XCSwiftPackageProductDependency", "package": i["pkgRef"], "productName": "BeockKit"}
        o[i[bf]] = {"isa": "PBXBuildFile", "productRef": i[dep]}

    # Phases
    for prefix, pkg_bf in [("beock", "beockPkgBuildFile"), ("watch", "watchPkgBuildFile")]:
        o[i[f"{prefix}Sources"]] = {"isa": "PBXSourcesBuildPhase", "buildActionMask": "2147483647", "files": [], "runOnlyForDeploymentPostprocessing": "0"}
        o[i[f"{prefix}Frameworks"]] = {"isa": "PBXFrameworksBuildPhase", "buildActionMask": "2147483647", "files": [i[pkg_bf]], "runOnlyForDeploymentPostprocessing": "0"}
        o[i[f"{prefix}Resources"]] = {"isa": "PBXResourcesBuildPhase", "buildActionMask": "2147483647", "files": [], "runOnlyForDeploymentPostprocessing": "0"}

    o[i["watchEmbedBuildFile"]] = {
        "isa": "PBXBuildFile", "fileRef": i["watchApp"],
        "settings": {"ATTRIBUTES": ["RemoveHeadersOnCopy"]},
    }
    o[i["beockEmbed"]] = {
        "isa": "PBXCopyFilesBuildPhase", "buildActionMask": "2147483647",
        "dstPath": "$(CONTENTS_FOLDER_PATH)/Watch", "dstSubfolderSpec": "16",
        "files": [i["watchEmbedBuildFile"]], "name": "Embed Watch Content",
        "runOnlyForDeploymentPostprocessing": "0",
    }
    o[i["watchProxy"]] = {
        "isa": "PBXContainerItemProxy", "containerPortal": i["project"], "proxyType": "1",
        "remoteGlobalIDString": i["watchTarget"], "remoteInfo": "BeockWatch",
    }
    o[i["watchDependency"]] = {"isa": "PBXTargetDependency", "target": i["watchTarget"], "targetProxy": i["watchProxy"]}

    # Widget extension phases, embedding and dependency
    o[i["widgetSources"]] = {"isa": "PBXSourcesBuildPhase", "buildActionMask": "2147483647", "files": [], "runOnlyForDeploymentPostprocessing": "0"}
    o[i["widgetFrameworks"]] = {"isa": "PBXFrameworksBuildPhase", "buildActionMask": "2147483647", "files": [], "runOnlyForDeploymentPostprocessing": "0"}
    o[i["widgetResources"]] = {"isa": "PBXResourcesBuildPhase", "buildActionMask": "2147483647", "files": [], "runOnlyForDeploymentPostprocessing": "0"}
    o[i["widgetEmbedBuildFile"]] = {
        "isa": "PBXBuildFile", "fileRef": i["widgetAppex"],
        "settings": {"ATTRIBUTES": ["RemoveHeadersOnCopy"]},
    }
    o[i["beockEmbedExtensions"]] = {
        "isa": "PBXCopyFilesBuildPhase", "buildActionMask": "2147483647",
        "dstPath": "", "dstSubfolderSpec": "13",
        "files": [i["widgetEmbedBuildFile"]], "name": "Embed Foundation Extensions",
        "runOnlyForDeploymentPostprocessing": "0",
    }
    o[i["widgetProxy"]] = {
        "isa": "PBXContainerItemProxy", "containerPortal": i["project"], "proxyType": "1",
        "remoteGlobalIDString": i["widgetTarget"], "remoteInfo": "BeockWidgets",
    }
    o[i["widgetDependency"]] = {"isa": "PBXTargetDependency", "target": i["widgetTarget"], "targetProxy": i["widgetProxy"]}

    # Targets
    o[i["beockTarget"]] = {
        "isa": "PBXNativeTarget",
        "buildConfigurationList": i["beockConfigList"],
        "buildPhases": [i["beockSources"], i["beockFrameworks"], i["beockResources"], i["beockEmbed"], i["beockEmbedExtensions"]],
        "buildRules": [],
        "dependencies": [i["watchDependency"], i["widgetDependency"]],
        "fileSystemSynchronizedGroups": [i["beockGroup"], i["sharedGroup"]],
        "name": "Beock",
        "packageProductDependencies": [i["beockPkgDep"]],
        "productName": "Beock",
        "productReference": i["beockApp"],
        "productType": "com.apple.product-type.application",
    }
    o[i["watchTarget"]] = {
        "isa": "PBXNativeTarget",
        "buildConfigurationList": i["watchConfigList"],
        "buildPhases": [i["watchSources"], i["watchFrameworks"], i["watchResources"]],
        "buildRules": [],
        "dependencies": [],
        "fileSystemSynchronizedGroups": [i["watchGroup"]],
        "name": "BeockWatch",
        "packageProductDependencies": [i["watchPkgDep"]],
        "productName": "BeockWatch",
        "productReference": i["watchApp"],
        "productType": "com.apple.product-type.application",
    }
    o[i["widgetTarget"]] = {
        "isa": "PBXNativeTarget",
        "buildConfigurationList": i["widgetConfigList"],
        "buildPhases": [i["widgetSources"], i["widgetFrameworks"], i["widgetResources"]],
        "buildRules": [],
        "dependencies": [],
        "fileSystemSynchronizedGroups": [i["widgetGroup"], i["sharedGroup"]],
        "name": "BeockWidgets",
        "productName": "BeockWidgets",
        "productReference": i["widgetAppex"],
        "productType": "com.apple.product-type.app-extension",
    }

    # Configurations
    for key, name, settings in [
        ("projDebug", "Debug", PROJECT_DEBUG), ("projRelease", "Release", PROJECT_RELEASE),
        ("beockDebug", "Debug", BEOCK_SETTINGS), ("beockRelease", "Release", BEOCK_SETTINGS),
        ("watchDebug", "Debug", WATCH_SETTINGS), ("watchRelease", "Release", WATCH_SETTINGS),
        ("widgetDebug", "Debug", WIDGET_SETTINGS), ("widgetRelease", "Release", WIDGET_SETTINGS),
    ]:
        o[i[key]] = {"isa": "XCBuildConfiguration", "buildSettings": settings, "name": name}
    for key, d, r in [
        ("projConfigList", "projDebug", "projRelease"),
        ("beockConfigList", "beockDebug", "beockRelease"),
        ("watchConfigList", "watchDebug", "watchRelease"),
        ("widgetConfigList", "widgetDebug", "widgetRelease"),
    ]:
        o[i[key]] = {
            "isa": "XCConfigurationList", "buildConfigurations": [i[d], i[r]],
            "defaultConfigurationIsVisible": "0", "defaultConfigurationName": "Release",
        }
    return o


def pbxproj() -> str:
    body = "".join(f"\t\t{k} = {render(v, 2)};\n" for k, v in sorted(objects().items()))
    return (
        "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 77;\n"
        f"\tobjects = {{\n{body}\t}};\n\trootObject = {IDS['project']};\n}}\n"
    )


def scheme() -> str:
    ref = (
        f'BuildableIdentifier = "primary" BlueprintIdentifier = "{IDS["beockTarget"]}" '
        'BuildableName = "Beock.app" BlueprintName = "Beock" ReferencedContainer = "container:Beock.xcodeproj"'
    )
    ref_xml = "<BuildableReference\n               " + ref.replace('" ', '"\n               ') + ">\n            </BuildableReference>"
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "2700" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            {ref_xml}
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
   </TestAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         {ref_xml}
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES">
   </ProfileAction>
   <AnalyzeAction buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""


def main() -> None:
    os.makedirs(os.path.join(PROJ, "xcshareddata", "xcschemes"), exist_ok=True)
    with open(os.path.join(PROJ, "project.pbxproj"), "w") as f:
        f.write(pbxproj())
    with open(os.path.join(PROJ, "xcshareddata", "xcschemes", "Beock.xcscheme"), "w") as f:
        f.write(scheme())
    print(f"Wrote {PROJ}")


if __name__ == "__main__":
    main()
