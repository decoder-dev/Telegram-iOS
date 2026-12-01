"""Select the macOS WASI SDK for the machine that runs the WebAssembly compiler."""

_ARCHIVE_RELEASE = "https://github.com/WebAssembly/wasi-sdk/releases/download/wasi-sdk-33/"
_ARCHIVE_SHA256 = {
    "arm64": "85c997a2665ead91673b5bb88b7d0df3fc8900df3bfa244f720d478187bbdc78",
    "x86_64": "18f3f201ba9734e6a4455b0b6410690395a55e9ffa9f6f5066f66083a94b93b3",
}

def _wasi_sdk_macos_archive_impl(repository_ctx):
    host_arch = repository_ctx.os.arch
    arch = {
        "aarch64": "arm64",
        "amd64": "x86_64",
    }.get(host_arch, host_arch)
    sha256 = _ARCHIVE_SHA256.get(arch)
    if sha256 == None:
        fail("No macOS WASI SDK for host architecture %s" % host_arch)
    archive = "wasi-sdk-33.0-%s-macos" % arch
    repository_ctx.download_and_extract(
        url = _ARCHIVE_RELEASE + archive + ".tar.gz",
        sha256 = sha256,
        strip_prefix = archive,
    )
    repository_ctx.file("BUILD.bazel", repository_ctx.attr.build_file_content)

wasi_sdk_macos_archive = repository_rule(
    implementation = _wasi_sdk_macos_archive_impl,
    attrs = {"build_file_content": attr.string(mandatory = True)},
)
