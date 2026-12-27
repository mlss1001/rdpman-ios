#!/usr/bin/env python3
"""生成 RdpMan.xcodeproj（经典格式 project.pbxproj + 共享 scheme）。

用法: python3 scripts/gen_xcodeproj.py
每次新增/删除 Swift 文件或资源后重新运行即可（macOS 上自带 python3）。

不依赖 XcodeGen；如果更愿意用 XcodeGen，仓库里也有等价的 project.yml。
"""
import hashlib
import os

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
APP = "RdpMan"
PROJECT = "RdpMan.xcodeproj"
BUNDLE_ID = "com.rdpman.ios"
DEPLOYMENT_TARGET = "16.0"

SKIP_DIRS = {".git", "build", "DerivedData"}
SOURCE_EXT = {".swift"}
RESOURCE_EXT = {".xcassets", ".storyboard", ".xib", ".png", ".json", ".strings"}
FILE_TYPES = {
    ".swift": "sourcecode.swift",
    ".h": "sourcecode.c.h",
    ".c": "sourcecode.c.c",
    ".m": "sourcecode.c.objc",
    ".plist": "text.plist.xml",
    ".entitlements": "text.plist.entitlements",
    ".xcassets": "folder.assetcatalog",
    ".json": "text.json",
    ".png": "image.png",
    ".md": "net.daringfireball.markdown",
}


def uid(*parts):
    return hashlib.md5("|".join(parts).encode("utf-8")).hexdigest()[:24].upper()


def quote(s):
    if s and all(c.isalnum() or c in "._/-" for c in s):
        return s
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def collect():
    """返回 [(relpath, ext)]，relpath 相对 RdpMan/。"""
    out = []
    for base, dirs, files in os.walk(os.path.join(ROOT, APP)):
        dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS)
        for f in sorted(files):
            if f == ".DS_Store":
                continue
            rel = os.path.relpath(os.path.join(base, f), os.path.join(ROOT, APP)).replace("\\", "/")
            out.append(rel)
        for d in list(dirs):
            if d.endswith(".xcassets"):
                rel = os.path.relpath(os.path.join(base, d), os.path.join(ROOT, APP)).replace("\\", "/")
                out.append(rel)
                dirs.remove(d)
    return sorted(set(out))


def main():
    files = collect()
    swift_files = [f for f in files if os.path.splitext(f)[1] in SOURCE_EXT]
    resource_files = [f for f in files if os.path.splitext(f)[1] in RESOURCE_EXT and f.endswith(".xcassets")]

    # ---------- 对象 id ----------
    proj_id = uid("project")
    main_group_id = uid("group", "<main>")
    products_group_id = uid("group", "Products")
    product_ref_id = uid("fileref", "RdpMan.app")
    target_id = uid("target", APP)
    sources_phase_id = uid("phase", "sources")
    frameworks_phase_id = uid("phase", "frameworks")
    resources_phase_id = uid("phase", "resources")
    proj_cfg_list_id = uid("cfglist", "project")
    target_cfg_list_id = uid("cfglist", "target")
    proj_debug_id = uid("cfg", "project", "Debug")
    proj_release_id = uid("cfg", "project", "Release")
    target_debug_id = uid("cfg", "target", "Debug")
    target_release_id = uid("cfg", "target", "Release")

    build_files = []
    file_refs = []
    for f in files:
        ext = os.path.splitext(f)[1]
        ftype = FILE_TYPES.get(ext, "text")
        ref_id = uid("fileref", f)
        file_refs.append((ref_id, f, ftype))
        if f in swift_files:
            build_files.append((uid("buildfile", f), ref_id, f))
        elif f in resource_files:
            build_files.append((uid("buildfile", f), ref_id, f))

    # ---------- 组树 ----------
    # 每组：name -> 子目录 dict / 文件列表
    tree = {}
    for f in files:
        parts = f.split("/")
        node = tree
        for p in parts[:-1]:
            node = node.setdefault(p, {})
        node.setdefault("__files__", []).append(f)

    group_lines = []
    children_of = {}

    app_group_id = uid("group", APP)

    def walk2(node, prefix):
        gid = uid("group", prefix)
        children = []
        for f in sorted(node.get("__files__", [])):
            children.append(uid("fileref", f))
        for key in sorted(k for k in node.keys() if k != "__files__"):
            children.append(walk2(node[key], prefix + "/" + key))
        children_of[gid] = children
        return gid

    # tree 里顶层是 "App"、"Models" 等，RdpMan 组包住它们
    app_children = []
    for key in sorted(k for k in tree.keys() if k != "__files__"):
        app_children.append(walk2(tree[key], key))
    for f in sorted(tree.get("__files__", [])):
        app_children.append(uid("fileref", f))
    children_of[app_group_id] = app_children

    # 输出所有非根组
    emitted_groups = set()

    def emit_group(gid, path):
        if gid in emitted_groups:
            return
        emitted_groups.add(gid)
        name = path if path else ""
        group_lines.append(f"\t\t{gid} /* {name} */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n")
        for c in children_of[gid]:
            group_lines.append(f"\t\t\t\t{c},\n")
        group_lines.append("\t\t\t);\n")
        group_lines.append(f"\t\t\tpath = {quote(path)};\n")
        group_lines.append("\t\t\tsourceTree = \"<group>\";\n\t\t};\n")

    def emit_tree(node, prefix):
        gid = uid("group", prefix)
        emit_group(gid, prefix.split("/")[-1] if "/" not in prefix else prefix)
        for key in sorted(k for k in node.keys() if k != "__files__"):
            emit_tree(node[key], prefix + "/" + key)

    for key in sorted(k for k in tree.keys() if k != "__files__"):
        emit_tree(tree[key], key)
    emit_group(app_group_id, APP)

    # main group 与 products group
    main_group = f"""\t\t{main_group_id} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{app_group_id} /* RdpMan */,
\t\t\t\t{products_group_id} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{products_group_id} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{product_ref_id} /* RdpMan.app */,
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};
"""
    # 修正：app 组和 products 组使用相对路径，app 组子组路径基于 RdpMan 目录时
    # 直接写相对于 RdpMan 组的路径，因此子组 path 用目录名即可。

    # ---------- 生成 pbxproj ----------
    lines = []
    lines.append("// !$*UTF8*$!\n{\n")
    lines.append("\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 56;\n\tobjects = {\n")

    # PBXBuildFile
    lines.append("\n/* Begin PBXBuildFile section */\n")
    for bid, ref, f in build_files:
        fname = os.path.basename(f)
        lines.append(f"\t\t{bid} /* {fname} in {'Sources' if f in swift_files else 'Resources'} */ = {{isa = PBXBuildFile; fileRef = {ref} /* {fname} */; }};\n")
    lines.append("/* End PBXBuildFile section */\n")

    # PBXFileReference
    lines.append("\n/* Begin PBXFileReference section */\n")
    lines.append(f"\t\t{product_ref_id} /* RdpMan.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = RdpMan.app; sourceTree = BUILT_PRODUCTS_DIR; }};\n")
    for ref_id, f, ftype in file_refs:
        fname = os.path.basename(f)
        lines.append(f"\t\t{ref_id} /* {fname} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype}; path = {quote(fname)}; sourceTree = \"<group>\"; }};\n")
    lines.append("/* End PBXFileReference section */\n")

    # PBXFrameworksBuildPhase
    lines.append(f"""
/* Begin PBXFrameworksBuildPhase section */
\t\t{frameworks_phase_id} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXFrameworksBuildPhase section */
""")

    # PBXGroup
    lines.append("\n/* Begin PBXGroup section */\n")
    lines.append(main_group)
    for g in group_lines:
        lines.append(g)
    lines.append("/* End PBXGroup section */\n")

    # PBXNativeTarget
    lines.append(f"""
/* Begin PBXNativeTarget section */
\t\t{target_id} /* RdpMan */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {target_cfg_list_id} /* Build configuration list for PBXNativeTarget "RdpMan" */;
\t\t\tbuildPhases = (
\t\t\t\t{sources_phase_id} /* Sources */,
\t\t\t\t{frameworks_phase_id} /* Frameworks */,
\t\t\t\t{resources_phase_id} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = RdpMan;
\t\t\tproductName = RdpMan;
\t\t\tproductReference = {product_ref_id} /* RdpMan.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
/* End PBXNativeTarget section */
""")

    # PBXProject
    lines.append(f"""
/* Begin PBXProject section */
\t\t{proj_id} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1500;
\t\t\t\tLastUpgradeCheck = 1500;
\t\t\t\tTargetAttributes = {{
\t\t\t\t\t{target_id} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 15.0;
\t\t\t\t\t}};
\t\t\t\t}};
\t\t\t}};
\t\t\tbuildConfigurationList = {proj_cfg_list_id} /* Build configuration list for PBXProject "RdpMan" */;
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = "zh-Hans";
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t\t"zh-Hans",
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {main_group_id};
\t\t\tproductRefGroup = {products_group_id} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{target_id} /* RdpMan */,
\t\t\t);
\t\t}};
/* End PBXProject section */
""")

    # Resources phase
    res_files = [b for b in build_files if b[2] in resource_files]
    lines.append(f"""
/* Begin PBXResourcesBuildPhase section */
\t\t{resources_phase_id} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
""")
    for bid, ref, f in res_files:
        lines.append(f"\t\t\t\t{bid} /* {os.path.basename(f)} in Resources */,\n")
    lines.append("\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};\n/* End PBXResourcesBuildPhase section */\n")

    # Sources phase
    src_files = [b for b in build_files if b[2] in swift_files]
    lines.append(f"""
/* Begin PBXSourcesBuildPhase section */
\t\t{sources_phase_id} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
""")
    for bid, ref, f in src_files:
        lines.append(f"\t\t\t\t{bid} /* {os.path.basename(f)} in Sources */,\n")
    lines.append("\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};\n/* End PBXSourcesBuildPhase section */\n")

    # Build configurations
    common_project = """\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ANALYZER_NONNULL = YES;
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tCLANG_ENABLE_OBJC_WEAK = YES;
\t\t\t\tENABLE_STRICT_OBJC_MSGSEND = YES;
\t\t\t\tGCC_C_LANGUAGE_STANDARD = gnu11;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 16.0;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSWIFT_VERSION = 5.0;
"""
    lines.append(f"""
/* Begin XCBuildConfiguration section */
\t\t{proj_debug_id} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
{common_project}\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;
\t\t\t\tENABLE_TESTABILITY = YES;
\t\t\t\tGCC_DYNAMIC_NO_PIC = NO;
\t\t\t\tGCC_OPTIMIZATION_LEVEL = 0;
\t\t\t\tGCC_PREPROCESSOR_DEFINITIONS = (
\t\t\t\t\t"DEBUG=1",
\t\t\t\t\t"$(inherited)",
\t\t\t\t);
\t\t\t\tMTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;
\t\t\t\tONLY_ACTIVE_ARCH = YES;
\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{proj_release_id} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
{common_project}\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tDEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
\t\t\t\tENABLE_NS_ASSERTIONS = NO;
\t\t\t\tMTL_ENABLE_DEBUG_INFO = NO;
\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-O";
\t\t\t\tVALIDATE_PRODUCT = YES;
\t\t\t}};
\t\t\tname = Release;
\t\t}};
\t\t{target_debug_id} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
\t\t\t\tCODE_SIGN_ENTITLEMENTS = "RdpMan/Support/RdpMan.entitlements";
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tDEVELOPMENT_TEAM = "";
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = "RdpMan/Support/Info.plist";
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 16.0;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t);
\t\t\t\tMARKETING_VERSION = 1.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = {BUNDLE_ID};
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
\t\t\t\tSUPPORTS_MACCATALYST = NO;
\t\t\t\tSWIFT_EMIT_LOC_STRINGS = NO;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{target_release_id} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
\t\t\t\tCODE_SIGN_ENTITLEMENTS = "RdpMan/Support/RdpMan.entitlements";
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tDEVELOPMENT_TEAM = "";
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = "RdpMan/Support/Info.plist";
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 16.0;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t);
\t\t\t\tMARKETING_VERSION = 1.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = {BUNDLE_ID};
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
\t\t\t\tSUPPORTS_MACCATALYST = NO;
\t\t\t\tSWIFT_EMIT_LOC_STRINGS = NO;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t}};
\t\t\tname = Release;
\t\t}};
/* End XCBuildConfiguration section */
""")

    lines.append(f"""
/* Begin XCConfigurationList section */
\t\t{proj_cfg_list_id} /* Build configuration list for PBXProject "RdpMan" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{proj_debug_id} /* Debug */,
\t\t\t\t{proj_release_id} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{target_cfg_list_id} /* Build configuration list for PBXNativeTarget "RdpMan" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{target_debug_id} /* Debug */,
\t\t\t\t{target_release_id} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
/* End XCConfigurationList section */
""")
    lines.append("\t};\n\trootObject = " + proj_id + " /* Project object */;\n}\n")

    proj_dir = os.path.join(ROOT, PROJECT)
    os.makedirs(os.path.join(proj_dir, "xcshareddata", "xcschemes"), exist_ok=True)
    with open(os.path.join(proj_dir, "project.pbxproj"), "w", encoding="utf-8", newline="\n") as f:
        f.write("".join(lines))

    scheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1500"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{target_id}"
               BuildableName = "RdpMan.app"
               BlueprintName = "RdpMan"
               ReferencedContainer = "container:RdpMan.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_id}"
            BuildableName = "RdpMan.app"
            BlueprintName = "RdpMan"
            ReferencedContainer = "container:RdpMan.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_id}"
            BuildableName = "RdpMan.app"
            BlueprintName = "RdpMan"
            ReferencedContainer = "container:RdpMan.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""
    with open(os.path.join(proj_dir, "xcshareddata", "xcschemes", "RdpMan.xcscheme"), "w", encoding="utf-8", newline="\n") as f:
        f.write(scheme)

    print(f"wrote {PROJECT}/project.pbxproj with {len(swift_files)} swift files, {len(res_files)} resources")
    print(f"wrote {PROJECT}/xcshareddata/xcschemes/RdpMan.xcscheme")


if __name__ == "__main__":
    main()
