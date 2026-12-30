# Changelog

All notable changes to `configdirector-openfeature-server-provider` are recorded here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the gem uses
[semantic versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.0] - 2026-12-30

### Added

- Configs can now have prerequisites. A config with prerequisites runs its targeting rules only for a context that
  meets every one of them: each prerequisite names another config and the values it has to serve that context, or
  must not serve it. The provider checks them on the host, before any targeting rule. A context that fails a
  prerequisite resolves to the config's not-met value with the OpenFeature reason `DEFAULT`, as a skipped percentage
  rollout does, and with the not-met value's variant: its variation's name, or its value ID for an unnamed variation
  or a config without variations. A prerequisite is also not met when its config is not among the configs the provider
  was sent, or when checking it would evaluate a sixth config of a chain of prerequisites. Checking a prerequisite is
  not an evaluation of the config it names, and ConfigDirector counts no evaluation of it.

  ConfigDirector sends a config's prerequisites only to provider versions that evaluate them. An earlier version is
  sent the config with no targeting rules and the not-met value as its default targeting rule value, so it serves
  every context the not-met value: upgrading is what makes the config's targeting rules apply to the contexts that
  meet its prerequisites. The change is in `configdirector-server-sdk`, which this release will require.

### Changed

- The flags a `PROVIDER_CONFIGURATION_CHANGED` event names now include the configs that depend on an updated or
  removed config: every config that has it as a prerequisite, directly or through a chain, after the configs the
  update carried. The same holds when an update carries a segment that the targeting rules of a prerequisite config
  use. The change is in `configdirector-server-sdk`, which this release will require.

## [0.2.0] - 2026-12-15

### Changed

- The provider now computes the IDs it reports to ConfigDirector for in-code default values with SHA-384 instead of
  SHA-256. ConfigDirector resolves IDs reported under either algorithm, so nothing changes in what you call or in
  the values served. The change is in `configdirector-server-sdk`, which this release will require.
- A telemetry report is now at most 10,485,760 bytes, the most ConfigDirector accepts, so a report is no longer
  refused whole for its size. A report fills up with the tracked events first, then the evaluations, then the
  captured contexts, and what does not fit is dropped at that flush and counted in the report's dropped counts; the
  provider logs one warning per report that drops entries this way, naming how many evaluations and captured
  contexts were left out. A report under the limit is sent exactly as before. The provider also no longer sends a
  captured context whose identifier or name has more than 256 characters or whose traits are more than 64 KB of
  JSON: the config is still evaluated with the context, and the report counts an invalid context submission with
  the reason, as ConfigDirector counted it on arrival until now. The change is in `configdirector-server-sdk`,
  which this release will require.
- A streaming connection or a poll that ConfigDirector rejects, meaning it answers with a 4xx status other than 429
  such as a 401 for a server SDK key it does not accept or a 404, no longer ends the connection for the life of the
  provider. The provider now keeps retrying on a rejection schedule whose steps are 1, 2, 4, 8, 16 and 32 minutes,
  then 60 minutes every time, counted by the rejections in a row, each wait a random length between half its step and
  the whole step, and it starts over at the first step once a connection or a poll succeeds. In polling mode the next
  poll after a rejected one waits the longer of the polling interval and the rejection wait, and polling returns to
  its interval once a poll is accepted. When a retry is accepted OpenFeature reports `READY` and the provider serves
  the configs' values, so an application recovers without a restart once the cause is repaired. The change is in
  `configdirector-server-sdk`, which this release will require.
- The first rejection in a row is reported as before: `set_provider_and_wait` raises
  `OpenFeature::SDK::ProviderInitializationError` with the error code `PROVIDER_NOT_READY`, OpenFeature reports the
  `ERROR` status and an error is logged. The logged message now names the status and the next wait, for example
  'Connection failed with status: 401. The client will try again in 45 seconds.', where it said the error was
  unrecoverable. In polling mode the message still carries ConfigDirector's answer in parentheses. Each later
  rejection in a row logs one warning naming the next wait. The change is in `configdirector-server-sdk`, which this
  release will require.
- A telemetry report that ConfigDirector rejects, meaning it answers with a 4xx status other than 413 and 429, no
  longer ends telemetry for the life of the provider. The provider now pauses telemetry for the wait of the same
  schedule, counted by the rejected reports in a row: it discards the telemetry it holds, collects and sends nothing
  during the pause, then collects again when the pause is over and sends its next report one flush interval later.
  The count starts over once a report is accepted. Evaluations and tracked events during a pause are not reported
  and are not counted as dropped. Each rejected report logs one warning naming the pause, for example 'A telemetry
  report was rejected with status 401. Telemetry is paused for 45 seconds.', where it said no more telemetry data
  would be sent. A report rejected while the provider is closing logs the warning without a pause. While telemetry
  is paused, the error for a context with an invalid kind is logged once per kind for the pause, and again after
  it; it was logged once for the rest of the process after telemetry ended. The change is in
  `configdirector-server-sdk`, which this release will require.

### Fixed

- When ConfigDirector refuses a request for values and its answer repeats the server SDK key written as JSON with
  `/` escaped as `\/`, or a line or paragraph separator escaped as `\u2028` or `\u2029`, the error the provider
  logs shows `[the server SDK key]` in its place again. With json 3.2.0 or later installed, the key appeared in
  the log as the answer wrote it. The fix is in `configdirector-server-sdk`, which this release will require.
- Telemetry now reports a value as its text only up to 500 UTF-16 code units, and by its value ID beyond that, as the
  other ConfigDirector SDKs do. An emoji, or any other character outside the Basic Multilingual Plane, counts as two
  code units, so a value that holds such characters can now be reported by its value ID where it was reported as its
  text before. ConfigDirector then shows the value the same way whichever SDK reported it. A value without such
  characters is reported as before. The fix is in `configdirector-server-sdk`, which this release will require.

## [0.1.0] - 2026-11-17

### Added

- `ConfigDirector::OpenFeature::ConfigDirectorProvider.new(server_sdk_key, metadata:, connection:, logger:,
  log_level:, telemetry:)`, required as `configdirector/openfeature`, an OpenFeature provider for
  `openfeature-sdk` 0.8.1 or later below 0.9, built on `configdirector-server-sdk` 0.1.0 or later below 1. It takes
  the options of `ConfigDirector.create_client` except `hooks`, raises what `create_client` raises, is named
  `ConfigDirectorProvider` to OpenFeature, and names itself `ruby-openfeature-server-provider` with its own version
  to ConfigDirector.
- The six typed reads of OpenFeature. A value served is a `TARGETING_MATCH` whose `variant` is the name of the
  variation served, or else the ID of the value; a percentage rollout skipped for a context without an identifier
  is a `DEFAULT` with the same `variant`; a config without a value is a `DEFAULT` without an error; a missing config
  is `FLAG_NOT_FOUND`, a value that cannot be read as the requested type `TYPE_MISMATCH`, and a read before any config
  arrives `PROVIDER_NOT_READY`. `fetch_number_value` reads any finite number, a whole number as an Integer and any
  other as a Float, whatever the class of the in-code default value.
- The evaluation context becomes a ConfigDirector context: the targeting key, or else an `id` attribute, and the
  `kind`, `name`, `traits` and `anonymous` attributes. An id or a name given as a Symbol, `true` or `false`, an
  Integer, a Float or a date is read as text, any other is left out, and a date is written as UTC text, inside the
  traits too.
- The provider reports its own `PROVIDER_READY` and `PROVIDER_ERROR` events. When no config arrives within the
  connection timeout, or ConfigDirector refuses the server SDK key, `set_provider_and_wait` raises
  `OpenFeature::SDK::ProviderInitializationError` with the error code `PROVIDER_NOT_READY` and the status is
  `ERROR`, until config arrives and the provider reports `PROVIDER_READY`. Offline values that cannot be loaded fail
  initialization with `GENERAL`.
- `PROVIDER_CONFIGURATION_CHANGED` each time configs are updated, with the keys the update carried followed by the
  keys it removed.
- `track` reports the event's value, its other fields as details and its evaluation context to ConfigDirector, and
  logs a warning instead of raising for an event it cannot pass on.
- `shutdown` closes the ConfigDirector client, which sends the telemetry it holds.
