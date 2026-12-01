"""Use the Studio plugin graph's execution and Android configurations."""

load("@rules_android//rules:android_split_transition.bzl", "android_split_transition")

_HOST_TOOLS = [
    Label("@com_google_protobuf//:protoc"),
    Label("@com_google_protobuf//src/google/protobuf/compiler/cpp:protoc-gen-cpp"),
    Label("@com_google_protobuf//upb_generator/c:protoc-gen-upb_stage1"),
    Label("@com_google_protobuf//upb_generator/minitable:protoc-gen-upb_minitable_stage1"),
    Label("@com_google_protobuf//upb_generator/reflection:protoc-gen-upbdefs"),
]

# These Android-configured artifacts are consumed by host-side plugin packaging.
_ANDROID_BINARIES = [
    Label("//tools/adt/idea/streaming/screen-sharing-agent:screen-sharing-agent.so.stripped"),
    Label("//tools/base/debuggers/native/coroutine/agent:coroutine_debugger_agent.so.stripped"),
    Label("//tools/base/deploy/agent/native:libswap.so.stripped"),
    Label("//tools/base/deploy/installer:install-server.stripped"),
    Label("//tools/base/deploy/installer:installer.stripped"),
    Label("//tools/base/process-monitor/process-tracker-agent:process-tracker"),
    Label("//tools/base/profiler/native/agent:libsupportjni.so.stripped"),
    Label("//tools/base/transport:transport_main.stripped"),
    Label("//tools/base/transport/native/agent:libjvmtiagent.so.stripped"),
]

def _file_deps(targets):
    return depset(transitive = [target[DefaultInfo].files for target in targets])

def _native_host_tools_impl(ctx):
    return [DefaultInfo(files = _file_deps(ctx.attr._tools))]

native_host_tools = rule(
    implementation = _native_host_tools_impl,
    attrs = {
        "_tools": attr.label_list(cfg = "exec", default = _HOST_TOOLS),
    },
)

def _native_android_shards_impl(ctx):
    groups = {}
    for abi, binaries in ctx.split_attr._binaries.items():
        outputs = _file_deps(binaries)
        if len(outputs.to_list()) != len(_ANDROID_BINARIES):
            fail("Unexpected native outputs for %s: %s" % (abi, outputs.to_list()))
        groups["native_" + abi.replace("-", "_")] = outputs
    return [OutputGroupInfo(**groups)]

native_android_shards = rule(
    implementation = _native_android_shards_impl,
    attrs = {
        "_binaries": attr.label_list(
            allow_files = True,
            cfg = android_split_transition,
            default = _ANDROID_BINARIES,
        ),
    },
)
