#!/usr/bin/env python3
"""Regenerates NovaBank-iOS/NovaBank.xcodeproj from the folders on disk.

Run it after adding, moving or deleting files outside Xcode: python3 ios/scripts/generate_xcodeproj.py
IDs are derived from paths, so an unchanged tree produces an identical project file.
Needs only the Python standard library.
"""
import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "NovaBank-iOS"
PROJECT = ROOT / "NovaBank.xcodeproj"
APP_FOLDERS = ["App", "Core", "Data", "DesignSystem", "Domain", "Features", "LiveActivities", "Resources"]
# Compiled into the widget extension as well as the app.
SHARED_WITH_WIDGETS = [
    "Core/Storage/WidgetSnapshot.swift", "DesignSystem/Colours/Palette.swift", "Domain/Entities/Money.swift", "LiveActivities/TransferActivityAttributes.swift",
    "Resources/Localizable.xcstrings",
]
TYPES = {
    ".swift": "sourcecode.swift", ".xcassets": "folder.assetcatalog", ".xcstrings": "text.json.xcstrings", ".xcprivacy": "text.xml",
    ".plist": "text.plist.xml", ".entitlements": "text.plist.entitlements", ".xcconfig": "text.xcconfig",
}

objects: dict[str, tuple[str, str]] = {}


def uid(*parts: str) -> str:
    return hashlib.sha256("/".join(parts).encode()).hexdigest()[:24].upper()


def quote(value) -> str:
    if isinstance(value, list):
        return "(" + "".join(f"{quote(v)}, " for v in value) + ")"
    if isinstance(value, dict):
        return "{" + " ".join(f"{quote(k)} = {quote(v)};" for k, v in value.items()) + "}"
    text = str(value)
    if text and all(c.isalnum() or c in "._/" for c in text):
        return text
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def add(isa: str, key: str, **fields) -> str:
    identifier = uid(isa, key)
    body = " ".join(f"{name} = {quote(value)};" for name, value in fields.items())
    objects[identifier] = (isa, f"\t\t{identifier} = {{isa = {isa}; {body}}};")
    return identifier


def reference(path: Path) -> str:
    relative = path.relative_to(ROOT).as_posix()
    return add("PBXFileReference", relative, lastKnownFileType=TYPES[path.suffix], path=path.name, sourceTree="<group>")


def visible(path: Path) -> bool:
    return not path.name.startswith((".", "__"))


def group(folder: Path) -> str:
    children = []
    for child in sorted(filter(visible, folder.iterdir()), key=lambda p: (p.is_file(), p.name)):
        if child.suffix in TYPES:
            children.append(reference(child))
        elif child.is_dir():
            children.append(group(child))
    return add("PBXGroup", folder.relative_to(ROOT).as_posix(), children=children, path=folder.name, sourceTree="<group>")


def members(folders: list[str]) -> list[Path]:
    found = []
    for name in folders:
        for path in sorted((ROOT / name).rglob("*")):
            inside_bundle = any(parent.suffix == ".xcassets" for parent in path.parents)
            if path.suffix in (".swift", ".xcassets", ".xcstrings", ".xcprivacy") and not inside_bundle:
                found.append(path)
    return found


def configurations(owner: str, common: dict, base: bool = False, debug: dict | None = None, release: dict | None = None) -> str:
    ids = []
    for name, extra in (("Debug", debug or {}), ("Release", release or {})):
        fields = {"buildSettings": {**common, **extra}, "name": name}
        if base:
            fields["baseConfigurationReference"] = uid("PBXFileReference", f"Config/{name}.xcconfig")
        ids.append(add("XCBuildConfiguration", f"{owner}/{name}", **fields))
    return add("XCConfigurationList", owner, buildConfigurations=ids, defaultConfigurationIsVisible=0, defaultConfigurationName="Release")


def target(name: str, product_type: str, product: str, file_type: str, files: list[Path], settings: dict, dependencies: list[str], extra_phases: list[str]) -> str:
    def build_files(paths):
        return [add("PBXBuildFile", f"{name}/{p.relative_to(ROOT).as_posix()}", fileRef=reference(p)) for p in paths]

    phase = {"buildActionMask": 2147483647, "runOnlyForDeploymentPostprocessing": 0}
    phases = [
        add("PBXSourcesBuildPhase", name, files=build_files([p for p in files if p.suffix == ".swift"]), **phase),
        add("PBXFrameworksBuildPhase", name, files=[], **phase),
        add("PBXResourcesBuildPhase", name, files=build_files([p for p in files if p.suffix != ".swift"]), **phase),
        *extra_phases,
    ]
    product_id = add("PBXFileReference", f"product/{name}", explicitFileType=file_type, includeInIndex=0, path=product, sourceTree="BUILT_PRODUCTS_DIR")
    links = []
    for dependency in dependencies:
        proxy = add("PBXContainerItemProxy", f"{name}->{dependency}", containerPortal=uid("PBXProject", "NovaBank"), proxyType=1, remoteGlobalIDString=uid("PBXNativeTarget", dependency), remoteInfo=dependency)
        links.append(add("PBXTargetDependency", f"{name}->{dependency}", target=uid("PBXNativeTarget", dependency), targetProxy=proxy))
    return add(
        "PBXNativeTarget", name, buildConfigurationList=configurations(name, settings), buildPhases=phases, buildRules=[], dependencies=links, name=name, productName=name,
        productReference=product_id, productType=product_type,
    )


def build() -> None:
    groups = [group(ROOT / name) for name in [*APP_FOLDERS, "Widgets", "Config", "NovaBankTests", "NovaBankUITests"]]
    embed = add(
        "PBXCopyFilesBuildPhase", "embed", buildActionMask=2147483647, dstPath="", dstSubfolderSpec=13, name="Embed Foundation Extensions", runOnlyForDeploymentPostprocessing=0,
        files=[add("PBXBuildFile", "embed/widgets", fileRef=uid("PBXFileReference", "product/NovaBankWidgets"), settings={"ATTRIBUTES": ["RemoveHeadersOnCopy"]})],
    )
    test = {"GENERATE_INFOPLIST_FILE": "YES", "PRODUCT_NAME": "$(TARGET_NAME)"}
    targets = [
        target("NovaBank", "com.apple.product-type.application", "NovaBank.app", "wrapper.application", members(APP_FOLDERS), {
            "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon", "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor", "CODE_SIGN_ENTITLEMENTS": "$(NOVABANK_ENTITLEMENTS)",
            "INFOPLIST_FILE": "Config/Info.plist", "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks", "PRODUCT_BUNDLE_IDENTIFIER": "$(NOVABANK_BUNDLE_ID)", "PRODUCT_NAME": "$(TARGET_NAME)",
        }, ["NovaBankWidgets"], [embed]),
        target("NovaBankWidgets", "com.apple.product-type.app-extension", "NovaBankWidgets.appex", "wrapper.app-extension", [*members(["Widgets"]), *[ROOT / p for p in SHARED_WITH_WIDGETS]], {
            "APPLICATION_EXTENSION_API_ONLY": "YES", "CODE_SIGN_ENTITLEMENTS": "Config/NovaBankWidgets.entitlements", "INFOPLIST_FILE": "Config/Widgets-Info.plist",
            "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks", "PRODUCT_BUNDLE_IDENTIFIER": "$(NOVABANK_BUNDLE_ID).widgets", "PRODUCT_NAME": "$(TARGET_NAME)", "SKIP_INSTALL": "YES",
        }, [], []),
        target("NovaBankTests", "com.apple.product-type.bundle.unit-test", "NovaBankTests.xctest", "wrapper.cfbundle", members(["NovaBankTests"]), {
            **test, "BUNDLE_LOADER": "$(TEST_HOST)", "PRODUCT_BUNDLE_IDENTIFIER": "$(NOVABANK_BUNDLE_ID).tests", "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/NovaBank.app/NovaBank",
        }, ["NovaBank"], []),
        target("NovaBankUITests", "com.apple.product-type.bundle.ui-testing", "NovaBankUITests.xctest", "wrapper.cfbundle", members(["NovaBankUITests"]), {
            **test, "PRODUCT_BUNDLE_IDENTIFIER": "$(NOVABANK_BUNDLE_ID).uitests", "TEST_TARGET_NAME": "NovaBank",
        }, ["NovaBank"], []),
    ]
    products = add("PBXGroup", "Products", children=[uid("PBXFileReference", f"product/{n}") for n in ("NovaBank", "NovaBankWidgets", "NovaBankTests", "NovaBankUITests")], name="Products", sourceTree="<group>")
    main = add("PBXGroup", "main", children=[*groups, products], sourceTree="<group>")
    settings = {
        "ALWAYS_SEARCH_USER_PATHS": "NO", "CLANG_ENABLE_MODULES": "YES", "CODE_SIGN_STYLE": "Automatic", "ENABLE_USER_SCRIPT_SANDBOXING": "YES", "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
        "SDKROOT": "iphoneos", "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator", "SWIFT_EMIT_LOC_STRINGS": "YES", "SWIFT_STRICT_CONCURRENCY": "complete",
    }
    project = add(
        "PBXProject", "NovaBank", attributes={"BuildIndependentTargetsInParallel": 1, "LastUpgradeCheck": 1600, "TargetAttributes": {uid("PBXNativeTarget", "NovaBankUITests"): {"TestTargetID": uid("PBXNativeTarget", "NovaBank")}, uid("PBXNativeTarget", "NovaBankTests"): {"TestTargetID": uid("PBXNativeTarget", "NovaBank")}}},
        buildConfigurationList=configurations("project", settings, base=True, debug={
            "DEBUG_INFORMATION_FORMAT": "dwarf", "ENABLE_TESTABILITY": "YES", "GCC_OPTIMIZATION_LEVEL": 0, "ONLY_ACTIVE_ARCH": "YES", "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG", "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
        }, release={"DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym", "SWIFT_COMPILATION_MODE": "wholemodule", "VALIDATE_PRODUCT": "YES"}),
        compatibilityVersion="Xcode 14.0", developmentRegion="en", hasScannedForEncodings=0, knownRegions=["en", "hi", "Base"], mainGroup=main, productRefGroup=products, projectDirPath="", projectRoot="", targets=targets,
    )
    sections = []
    for isa in sorted({isa for isa, _ in objects.values()}):
        lines = sorted(line for kind, line in objects.values() if kind == isa)
        sections.append(f"\n/* Begin {isa} section */\n" + "\n".join(lines) + f"\n/* End {isa} section */")
    PROJECT.mkdir(exist_ok=True)
    (PROJECT / "project.pbxproj").write_text(
        "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 56;\n\tobjects = {\n" + "\n".join(sections) + f"\n\t}};\n\trootObject = {project};\n}}\n")
    write_scheme()


def write_scheme() -> None:
    def ref(name: str, product: str) -> str:
        return (f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid("PBXNativeTarget", name)}" BuildableName="{product}" '
                f'BlueprintName="{name}" ReferencedContainer="container:NovaBank.xcodeproj"/>')

    app = ref("NovaBank", "NovaBank.app")
    tests = "".join(f'<TestableReference skipped="NO">{ref(n, n + ".xctest")}</TestableReference>' for n in ("NovaBankTests", "NovaBankUITests"))
    folder = PROJECT / "xcshareddata" / "xcschemes"
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "NovaBank.xcscheme").write_text(f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.7">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
    <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{app}</BuildActionEntry>
  </BuildActionEntries></BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES" codeCoverageEnabled="YES"><Testables>{tests}</Testables></TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES">
    <BuildableProductRunnable runnableDebuggingMode="0">{app}</BuildableProductRunnable>
    <CommandLineArguments><CommandLineArgument argument="-demoServer" isEnabled="NO"/></CommandLineArguments>
  </LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{app}</BuildableProductRunnable></ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
""")


if __name__ == "__main__":
    build()
    print(f"Wrote {PROJECT.relative_to(ROOT.parent)} with {len(objects)} objects")
