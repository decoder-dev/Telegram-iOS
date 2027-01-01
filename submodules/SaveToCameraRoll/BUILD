load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "SaveToCameraRoll",
    module_name = "SaveToCameraRoll",
    srcs = glob([
		"Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/Postbox:Postbox",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/Display:Display",
        "//submodules/PresentationDataUtils:PresentationDataUtils",
        "//submodules/AccountContext:AccountContext",
        "//submodules/DeviceAccess:DeviceAccess",
        "//submodules/LegacyComponents:LegacyComponents",
        "//submodules/TelegramUIPreferences",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoSafeExport",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoMessageData",
    ],
    visibility = [
        "//visibility:public",
    ],
)
