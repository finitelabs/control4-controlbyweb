# <span style="color:#004e7c">Changelog</span>

<!--
Template for a new release entry (copy below the heading, fill in, uncomment):

## v[Version] - YYYY-MM-DD

### Added
- Added

### Fixed
- Fixed

### Changed
- Changed

### Removed
- Removed
-->

## v20261129 - 2026-11-29

### Added

- Added the ControlByWeb driver, which installs over the earlier ControlByWeb
  driver and keeps its connections, variables, settings and programming
- Added support for the 400 Series and current WebRelays, the older numbered
  models and the original WebRelay
- Added a connection for each relay, input, digital I/O, temperature sensor and
  humidity sensor the module reports, new ones named as on the module
- Added a variable for each reading the module reports
- Added programming commands to set, toggle and pulse relays, and to set
  registers, counters and analog outputs
- Added a Use HTTPS property to reach the module over a secure connection
  <!-- #ifdef DRIVERCENTRAL -->
- Added a Support Code property, a Cloud Monitoring property, Enabled by
  default, and a Diagnostics Snapshot action
  <!-- #endif -->
