"""Zero-dependency Starlark build settings for GregTech execution timing."""

RealtimeInfo = provider(fields = ["value"])
TpsInfo = provider(fields = ["value"])

def _bool_flag_impl(ctx):
    return [RealtimeInfo(value = ctx.build_setting_value)]

bool_flag = rule(
    implementation = _bool_flag_impl,
    build_setting = config.bool(flag = True),
)

def _int_flag_impl(ctx):
    return [TpsInfo(value = ctx.build_setting_value)]

int_flag = rule(
    implementation = _int_flag_impl,
    build_setting = config.int(flag = True),
)
