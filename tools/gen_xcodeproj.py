#!/usr/bin/env python3
"""生成 mPDF.xcodeproj（无第三方依赖，纯标准 pbxproj）。

用法：python3 tools/gen_xcodeproj.py
每次新增/删除源文件后重跑即可；ID 由路径哈希决定，稳定可复现。

签名 Team 不写死在仓库里，用环境变量传入：
    MPDF_TEAM=XXXXXXXXXX python3 tools/gen_xcodeproj.py
留空则生成无 Team 的工程，首次构建前在 Xcode 的 Signing & Capabilities 里选一次即可。
"""
import hashlib
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJECT = "mPDF"
BUNDLE_ID = "com.yin.mpdf.ios"
DEPLOYMENT_TARGET = "17.0"
MARKETING_VERSION = "1.0.0"
# 签名 Team 取环境变量 MPDF_TEAM；公开仓库不提交个人 Team ID
DEVELOPMENT_TEAM = os.environ.get("MPDF_TEAM", "")
SWIFT_VERSION = "5.0"

SOURCE_DIRS = ["Sources/SealCore", "Sources/App"]
RESOURCE_DIRS = ["Resources"]


def uid(key: str) -> str:
    return hashlib.md5(key.encode()).hexdigest()[:24].upper()


def collect_sources():
    files = []
    for d in SOURCE_DIRS:
        for p in sorted((ROOT / d).rglob("*.swift")):
            files.append(p)
    return files


def collect_resources():
    out = []
    for d in RESOURCE_DIRS:
        base = ROOT / d
        if not base.exists():
            continue
        for p in sorted(base.iterdir()):
            if p.name == "Info.plist":
                continue
            if p.suffix in {".xcassets", ".json", ".png"} or p.is_dir():
                out.append(p)
    return out


def file_type(p: Path) -> str:
    if p.suffix == ".swift":
        return "sourcecode.swift"
    if p.suffix == ".xcassets":
        return "folder.assetcatalog"
    if p.suffix == ".png":
        return "image.png"
    if p.suffix == ".json":
        return "text.json"
    return "folder"


def main():
    sources = collect_sources()
    resources = collect_resources()

    build_files = []
    file_refs = []
    group_children = {}          # 目录相对路径 -> [uid]
    src_phase_files = []
    res_phase_files = []

    for p in sources + resources:
        rel = p.relative_to(ROOT).as_posix()
        fref = uid("ref:" + rel)
        bfile = uid("build:" + rel)
        file_refs.append(
            f'\t\t{fref} /* {p.name} */ = {{isa = PBXFileReference; '
            f'lastKnownFileType = {file_type(p)}; path = "{p.name}"; '
            f'sourceTree = "<group>"; }};'
        )
        is_source = p.suffix == ".swift"
        build_files.append(
            f'\t\t{bfile} /* {p.name} in {"Sources" if is_source else "Resources"} */ = '
            f'{{isa = PBXBuildFile; fileRef = {fref} /* {p.name} */; }};'
        )
        (src_phase_files if is_source else res_phase_files).append(
            f'\t\t\t\t{bfile} /* {p.name} */,'
        )
        parent = p.parent.relative_to(ROOT).as_posix()
        group_children.setdefault(parent, []).append((fref, p.name))

    # 分组（按目录层级建树）
    children_files = {}
    for d, items in group_children.items():
        children_files.setdefault(d, []).extend(items)
    # Info.plist 也挂进 Resources 组
    children_files.setdefault("Resources", []).append((uid("ref:Resources/Info.plist"), "Info.plist"))

    all_dirs = set(children_files.keys())
    for d in list(all_dirs):
        parts = d.split("/")
        for i in range(1, len(parts)):
            all_dirs.add("/".join(parts[:i]))

    subdirs = {}
    for d in sorted(all_dirs):
        parent = d.rsplit("/", 1)[0] if "/" in d else None
        if parent:
            subdirs.setdefault(parent, []).append(d)

    group_uid_by_dir = {d: uid("group:" + d) for d in all_dirs}
    groups = []
    for d in sorted(all_dirs, key=lambda s: (s.count("/"), s)):
        gid = group_uid_by_dir[d]
        rows = [f'\t\t\t\t{u} /* {n} */,' for u, n in children_files.get(d, [])]
        rows += [f'\t\t\t\t{group_uid_by_dir[sub]} /* {Path(sub).name} */,'
                 for sub in subdirs.get(d, [])]
        groups.append(
            f'\t\t{gid} /* {d} */ = {{\n'
            f'\t\t\tisa = PBXGroup;\n'
            f'\t\t\tchildren = (\n' + "\n".join(rows) + '\n\t\t\t);\n'
            f'\t\t\tpath = "{Path(d).name}";\n'
            f'\t\t\tsourceTree = "<group>";\n'
            f'\t\t}};'
        )

    products_group = uid("group:products")
    groups.append(
        f'\t\t{products_group} /* Products */ = {{\n'
        f'\t\t\tisa = PBXGroup;\n'
        f'\t\t\tchildren = (\n\t\t\t\t{uid("product")} /* {PROJECT}.app */,\n\t\t\t);\n'
        f'\t\t\tname = Products;\n'
        f'\t\t\tsourceTree = "<group>";\n'
        f'\t\t}};'
    )

    main_group = uid("group:main")
    root_rows = [f'\t\t\t\t{group_uid_by_dir[d]} /* {d} */,'
                 for d in sorted(all_dirs) if "/" not in d]
    root_rows.append(f'\t\t\t\t{products_group} /* Products */,')
    groups.append(
        f'\t\t{main_group} = {{\n'
        f'\t\t\tisa = PBXGroup;\n'
        f'\t\t\tchildren = (\n' + "\n".join(root_rows) + '\n\t\t\t);\n'
        f'\t\t\tsourceTree = "<group>";\n'
        f'\t\t}};'
    )

    file_refs.append(
        f'\t\t{uid("ref:Resources/Info.plist")} /* Info.plist */ = {{isa = PBXFileReference; '
        f'lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = "<group>"; }};'
    )
    file_refs.append(
        f'\t\t{uid("product")} /* {PROJECT}.app */ = {{isa = PBXFileReference; '
        f'explicitFileType = wrapper.application; includeInIndex = 0; '
        f'path = "{PROJECT}.app"; sourceTree = BUILT_PRODUCTS_DIR; }};'
    )

    target = uid("target")
    project = uid("project")
    src_phase = uid("phase:sources")
    res_phase = uid("phase:resources")
    fw_phase = uid("phase:frameworks")
    cfg_project_list = uid("cfglist:project")
    cfg_target_list = uid("cfglist:target")
    cfg_proj_debug = uid("cfg:project:debug")
    cfg_proj_release = uid("cfg:project:release")
    cfg_tgt_debug = uid("cfg:target:debug")
    cfg_tgt_release = uid("cfg:target:release")

    common = f"""\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tENABLE_USER_SCRIPT_SANDBOXING = YES;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = {DEPLOYMENT_TARGET};
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSWIFT_VERSION = {SWIFT_VERSION};
\t\t\t\tTARGETED_DEVICE_FAMILY = 1;
"""

    def proj_cfg(uid_, name, extra):
        return (
            f'\t\t{uid_} /* {name} */ = {{\n'
            f'\t\t\tisa = XCBuildConfiguration;\n'
            f'\t\t\tbuildSettings = {{\n{common}{extra}\t\t\t}};\n'
            f'\t\t\tname = {name};\n'
            f'\t\t}};'
        )

    debug_extra = """\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;
\t\t\t\tENABLE_TESTABILITY = YES;
\t\t\t\tGCC_OPTIMIZATION_LEVEL = 0;
\t\t\t\tONLY_ACTIVE_ARCH = YES;
\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";
"""
    release_extra = """\t\t\t\tDEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
\t\t\t\tENABLE_NS_ASSERTIONS = NO;
\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-O";
"""
    target_settings = f"""\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
\t\t\t\tASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tDEVELOPMENT_TEAM = {DEVELOPMENT_TEAM};
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = Resources/Info.plist;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t);
\t\t\t\tMARKETING_VERSION = {MARKETING_VERSION};
\t\t\t\tOTHER_SWIFT_FLAGS = "-plugin-path $(DEVELOPER_DIR)/Platforms/iPhoneOS.platform/Developer/usr/lib/swift/host/plugins";
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = {BUNDLE_ID};
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;
"""

    out = f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{
\t}};
\tobjectVersion = 56;
\tobjects = {{

/* Begin PBXBuildFile section */
{chr(10).join(build_files)}
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
{chr(10).join(file_refs)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
\t\t{fw_phase} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
{chr(10).join(groups)}
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
\t\t{target} /* {PROJECT} */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {cfg_target_list} /* Build configuration list for PBXNativeTarget "{PROJECT}" */;
\t\t\tbuildPhases = (
\t\t\t\t{src_phase} /* Sources */,
\t\t\t\t{fw_phase} /* Frameworks */,
\t\t\t\t{res_phase} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = {PROJECT};
\t\t\tproductName = {PROJECT};
\t\t\tproductReference = {uid("product")} /* {PROJECT}.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{project} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1500;
\t\t\t\tLastUpgradeCheck = 1500;
\t\t\t\tTargetAttributes = {{
\t\t\t\t\t{target} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 15.0;
\t\t\t\t\t}};
\t\t\t\t}};
\t\t\t}};
\t\t\tbuildConfigurationList = {cfg_project_list} /* Build configuration list for PBXProject "{PROJECT}" */;
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = "zh-Hans";
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t\tBase,
\t\t\t\t"zh-Hans",
\t\t\t);
\t\t\tmainGroup = {main_group};
\t\t\tproductRefGroup = {products_group} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{target} /* {PROJECT} */,
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
\t\t{res_phase} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{chr(10).join(res_phase_files)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
\t\t{src_phase} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{chr(10).join(src_phase_files)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
{proj_cfg(cfg_proj_debug, "Debug", debug_extra)}
{proj_cfg(cfg_proj_release, "Release", release_extra)}
{proj_cfg(cfg_tgt_debug, "Debug", target_settings)}
{proj_cfg(cfg_tgt_release, "Release", target_settings)}
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
\t\t{cfg_project_list} /* Build configuration list for PBXProject "{PROJECT}" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{cfg_proj_debug} /* Debug */,
\t\t\t\t{cfg_proj_release} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{cfg_target_list} /* Build configuration list for PBXNativeTarget "{PROJECT}" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{cfg_tgt_debug} /* Debug */,
\t\t\t\t{cfg_tgt_release} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
/* End XCConfigurationList section */
\t}};
\trootObject = {project} /* Project object */;
}}
"""

    proj_dir = ROOT / f"{PROJECT}.xcodeproj"
    if not proj_dir.exists():
        proj_dir.mkdir(parents=True)
    (proj_dir / "project.pbxproj").write_text(out, encoding="utf-8")

    # 共享 scheme，方便 xcodebuild -scheme
    scheme_dir = proj_dir / "xcshareddata" / "xcschemes"
    if not scheme_dir.exists():
        scheme_dir.mkdir(parents=True)
    scheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1500" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{target}"
               BuildableName = "{PROJECT}.app"
               BlueprintName = "{PROJECT}"
               ReferencedContainer = "container:{PROJECT}.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
   </TestAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target}"
            BuildableName = "{PROJECT}.app"
            BlueprintName = "{PROJECT}"
            ReferencedContainer = "container:{PROJECT}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target}"
            BuildableName = "{PROJECT}.app"
            BlueprintName = "{PROJECT}"
            ReferencedContainer = "container:{PROJECT}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""
    (scheme_dir / f"{PROJECT}.xcscheme").write_text(scheme, encoding="utf-8")
    print(f"生成 {proj_dir}（源文件 {len(sources)}，资源 {len(resources)}）")


if __name__ == "__main__":
    main()
