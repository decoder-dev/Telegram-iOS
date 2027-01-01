load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")
swift_library(
    name = "DualRoundVideoSafeExport",
    module_name = "DualRoundVideoSafeExport",
    srcs = glob(["Sources/*.swift"]),
    deps = ["//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel"],
    visibility = ["//visibility:public"],
)
swift_test(
    name = "DualRoundVideoSafeExportTests",
    srcs = glob(["Tests/*.swift"]),
    deps = [":DualRoundVideoSafeExport", "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel"],
)
