# moq_api (vendored)

This is a vendored copy of the `dart/moq` package from
[moq-dev/moq](https://github.com/moq-dev/moq) (MIT licensed), pinned to the
revision that matches the published [`moq_ffi` 0.4.3](https://pub.dev/packages/moq_ffi)
bindings.

Why vendor instead of depending on `package:moq` from pub.dev? The upstream
wrapper had not been published at the time of this app, and the wrapper API is
declared experimental. Vendoring keeps the app compiling against the published,
prebuilt `moq_ffi` 0.4.3 native libraries (Android + Windows included).

Files copied verbatim from `moq-dev/moq` `dart/moq/lib` at tag
`moq-ffi-v0.4.3` (commit `79519817cb386f15265a62cd6fd399562bea77fb`):

- `lib/moq_api.dart` (originally `lib/moq.dart`)
- `lib/src/aliases.dart`
- `lib/src/client.dart`
- `lib/src/durations.dart`
- `lib/src/server.dart`
