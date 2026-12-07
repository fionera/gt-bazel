"""Zero-dependency Starlark test helpers for GregTech in Bazel."""

def _allow_analysis_failures_transition_impl(_settings, _attr):
    return {"//command_line_option:allow_analysis_failures": True}

_allow_analysis_failures_transition = analysis_test_transition(
    settings = {
        "//command_line_option:allow_analysis_failures": True,
    },
)

def _gt_analysis_failure_test_impl(ctx):
    target = ctx.attr.target_under_test[0]
    expected = ctx.attr.expected_error

    if AnalysisFailureInfo not in target:
        return [
            AnalysisTestResultInfo(
                success = False,
                message = "Expected target {} to fail analysis with '{}', but analysis succeeded!".format(
                    target.label,
                    expected,
                ),
            ),
        ]

    causes = target[AnalysisFailureInfo].causes.to_list()
    messages = [c.message for c in causes]
    joined = "\n".join(messages)
    if expected not in joined:
        return [
            AnalysisTestResultInfo(
                success = False,
                message = "Target {} failed analysis, but expected substring '{}' was not found in:\n{}".format(
                    target.label,
                    expected,
                    joined,
                ),
            ),
        ]

    return [
        AnalysisTestResultInfo(
            success = True,
            message = "Confirmed expected analysis failure: " + expected,
        ),
    ]

gt_analysis_failure_test = rule(
    implementation = _gt_analysis_failure_test_impl,
    analysis_test = True,
    attrs = {
        "target_under_test": attr.label(
            mandatory = True,
            cfg = _allow_analysis_failures_transition,
        ),
        "expected_error": attr.string(mandatory = True),
    },
)

def _gt_python_test_impl(ctx):
    script = ctx.file.src
    runner = ctx.actions.declare_file(ctx.label.name + "_runner.sh")

    data_files = []
    args = []
    for key, target in ctx.attr.manifests.items():
        files = target[DefaultInfo].files.to_list()
        if len(files) != 1:
            fail("Manifest entry '{}' must provide exactly 1 file, got {}.".format(key, len(files)))
        f = files[0]
        data_files.append(f)
        args.append("--manifest {}={}".format(key, f.short_path))

    for group_key, target in ctx.attr.output_group_manifests.items():
        # group_key format: "alias:group_name"
        parts = group_key.split(":")
        if len(parts) != 2:
            fail("output_group_manifests key must be 'alias:group_name', got '{}'.".format(group_key))
        alias, group_name = parts
        og = target[OutputGroupInfo]
        files = getattr(og, group_name).to_list()
        if len(files) != 1:
            fail("Output group '{}' on '{}' must provide 1 file.".format(group_name, target.label))
        f = files[0]
        data_files.append(f)
        args.append("--manifest {}={}".format(alias, f.short_path))

    ctx.actions.write(
        output = runner,
        content = "#!/usr/bin/env bash\nset -euo pipefail\nexec python3 {} {}\n".format(
            script.short_path,
            " ".join(args),
        ),
        is_executable = True,
    )

    runfiles = ctx.runfiles(files = [script] + data_files)
    return [
        DefaultInfo(
            executable = runner,
            runfiles = runfiles,
        ),
    ]

gt_python_test = rule(
    implementation = _gt_python_test_impl,
    test = True,
    attrs = {
        "src": attr.label(allow_single_file = [".py"], mandatory = True),
        "manifests": attr.string_keyed_label_dict(default = {}),
        "output_group_manifests": attr.string_keyed_label_dict(default = {}),
    },
)
