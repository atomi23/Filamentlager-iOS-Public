from pathlib import Path
import hashlib,sys
ROOT=Path(__file__).resolve().parents[1]
def i(name):return hashlib.sha256(name.encode()).hexdigest()[:24].upper()
def refs(names):return "("+",".join(i(n) for n in names)+",)" if names else "()"
objects={}
def add(n,body):objects[i(n)]=body
sources=["Sources/Core/FilamentCore.swift","Sources/Core/PresentationPolicy.swift","Sources/Core/SpoolAppearance.swift","Sources/Core/OfflineStore.swift","Sources/Core/SpoolEditReceipt.swift","Sources/Core/ExistingProductResolver.swift","Sources/Core/OnlineActions.swift","Sources/Core/RefillActions.swift","Sources/Core/Enrollment.swift","Sources/Core/CarrierKind.swift","Sources/Core/AliasReplacement.swift","Sources/Core/AliasV2Placement.swift","Sources/Core/LabelEvidence.swift","Sources/Core/VisualColorOverlay.swift","Sources/Core/NewProductEnrollment.swift","Sources/Core/IntakeV5.swift","Sources/Core/BatchLabels.swift","Sources/Core/LabelPool.swift","Sources/Core/PlacementPolicy.swift","Sources/Core/InventoryReview.swift","Sources/Core/BambuManual.swift","App/FilamentlagerApp.swift","App/MobileEditor.swift","App/OnlineEditors.swift","App/RefillEditors.swift","App/EnrollmentEditor.swift","App/EnrollmentDraftWizard.swift","App/NativeBatchLabels.swift","App/NativePoolClaim.swift","App/NativeAssignmentWizard.swift","App/GuidedCarrierFinish.swift","App/NativeRollInfo.swift","App/BambuAliasWizard.swift","App/NativeInventoryReview.swift","App/PresentationViews.swift","App/NativeSpoolAppearance.swift","App/NativeBambuManualPage.swift","App/NativeStockDetail.swift","App/AliasReplacementWizard.swift","App/AliasPlacementPage.swift","App/NativeIntakeWizard.swift","App/NFCController.swift","App/CodeScanner.swift","App/LabelOCR.swift"]
for f in sources:
    add(f,'isa=PBXFileReference;lastKnownFileType=sourcecode.swift;path="'+f+'";sourceTree="<group>";')
    add(f+"build",'isa=PBXBuildFile;fileRef='+i(f)+';')
for f in ["App/Info.plist","App/Filamentlager.entitlements"]:
    add(f,'isa=PBXFileReference;lastKnownFileType=text.plist.xml;path="'+f+'";sourceTree="<group>";')
assets="App/Assets.xcassets"
add(assets,'isa=PBXFileReference;lastKnownFileType=folder.assetcatalog;path="'+assets+'";sourceTree="<group>";')
add(assets+"build",'isa=PBXBuildFile;fileRef='+i(assets)+';')
add("product",'isa=PBXFileReference;explicitFileType=wrapper.application;includeInIndex=0;path=Filamentlager.app;sourceTree=BUILT_PRODUCTS_DIR;')
add("products",'isa=PBXGroup;children='+refs(["product"])+';name=Products;sourceTree="<group>";')
add("main",'isa=PBXGroup;children='+refs(sources+[assets,"App/Info.plist","App/Filamentlager.entitlements","products"])+';sourceTree="<group>";')
add("sources",'isa=PBXSourcesBuildPhase;buildActionMask=2147483647;files='+refs([f+"build" for f in sources])+';runOnlyForDeploymentPostprocessing=0;')
for phase,kind in [("frameworks","PBXFrameworksBuildPhase"),("resources","PBXResourcesBuildPhase")]:
    add(phase,'isa='+kind+';buildActionMask=2147483647;files='+refs([assets+"build"] if phase=="resources" else [])+';runOnlyForDeploymentPostprocessing=0;')
add("target",'isa=PBXNativeTarget;buildConfigurationList='+i("targetcfg")+';buildPhases='+refs(["sources","frameworks","resources"])+';buildRules=();dependencies=();name=Filamentlager;productName=Filamentlager;productReference='+i("product")+';productType="com.apple.product-type.application";')
add("project",'isa=PBXProject;attributes={LastUpgradeCheck=1600;TargetAttributes={'+i("target")+'={CreatedOnToolsVersion=16.0;SystemCapabilities={com.apple.NearFieldCommunicationTagReading={enabled=1;};};};};};buildConfigurationList='+i("projectcfg")+';compatibilityVersion="Xcode 14.0";developmentRegion=de;hasScannedForEncodings=0;knownRegions=(de,en,Base);mainGroup='+i("main")+';productRefGroup='+i("products")+';projectDirPath="";projectRoot="";targets='+refs(["target"])+';')
for config in ("Debug","Release"):
    opt='SWIFT_OPTIMIZATION_LEVEL="-Onone";' if config=="Debug" else 'SWIFT_OPTIMIZATION_LEVEL="-O";'
    add("project"+config,'isa=XCBuildConfiguration;buildSettings={CLANG_ENABLE_MODULES=YES;SDKROOT=iphoneos;IPHONEOS_DEPLOYMENT_TARGET=16.0;SWIFT_VERSION=5.0;'+opt+'};name='+config+';')
    add("target"+config,'isa=XCBuildConfiguration;buildSettings={PRODUCT_NAME=Filamentlager;PRODUCT_BUNDLE_IDENTIFIER=org.filamentlager.mobile;GENERATE_INFOPLIST_FILE=NO;INFOPLIST_FILE=App/Info.plist;CODE_SIGN_ENTITLEMENTS=App/Filamentlager.entitlements;IPHONEOS_DEPLOYMENT_TARGET=16.0;SWIFT_VERSION=5.0;TARGETED_DEVICE_FAMILY=1;SUPPORTED_PLATFORMS="iphoneos iphonesimulator";ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon;MARKETING_VERSION=0.2.13;CURRENT_PROJECT_VERSION=33;"OTHER_LDFLAGS[sdk=iphoneos26*]"="$(inherited) -weak_framework FoundationModels";"OTHER_LDFLAGS[sdk=iphonesimulator26*]"="$(inherited) -weak_framework FoundationModels";'+opt+'};name='+config+';')
for prefix in ("project","target"):
    add(prefix+"cfg",'isa=XCConfigurationList;buildConfigurations='+refs([prefix+"Debug",prefix+"Release"])+';defaultConfigurationIsVisible=0;defaultConfigurationName=Release;')
pbx="// !$*UTF8*$!\n{archiveVersion=1;classes={};objectVersion=56;objects={\n"+"\n".join(k+"={"+v+"};" for k,v in sorted(objects.items()))+"\n};rootObject="+i("project")+";}\n"
scheme='<?xml version="1.0" encoding="UTF-8"?>\n<Scheme LastUpgradeVersion="1600" version="1.7"><BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="'+i("target")+'" BuildableName="Filamentlager.app" BlueprintName="Filamentlager" ReferencedContainer="container:Filamentlager.xcodeproj"/></BuildActionEntry></BuildActionEntries></BuildAction><TestAction buildConfiguration="Debug"/><LaunchAction buildConfiguration="Debug"><BuildableProductRunnable runnableDebuggingMode="0"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="'+i("target")+'" BuildableName="Filamentlager.app" BlueprintName="Filamentlager" ReferencedContainer="container:Filamentlager.xcodeproj"/></BuildableProductRunnable></LaunchAction><ProfileAction buildConfiguration="Release"/><AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/></Scheme>\n'
for rel,content in [("Filamentlager.xcodeproj/project.pbxproj",pbx),("Filamentlager.xcodeproj/xcshareddata/xcschemes/Filamentlager.xcscheme",scheme)]:
    path=ROOT/rel
    if "--check" in sys.argv:
        assert path.read_text()==content, f"Project drift: {rel}"
    else:
        path.parent.mkdir(parents=True,exist_ok=True)
        path.write_text(content,encoding="utf-8")
print("PROJECT_GENERATION_PASS")
