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

## v20261231 - 2026-12-31

### Added

- Added support for the WebRelay-Quad, with a connection for each of its four
  relays.

### Fixed

- Fixed the original WebRelay not connecting, with Driver Status staying at
  Module not responding.

<!-- #ifdef OSS -->

- Fixed the Prerelease Update Channel installing an older release when a newer
  beta was out.
- Fixed Update Drivers going back to an older release after Update Channel was
  set to Production.
- Fixed a failed driver update leaving the driver file empty or cut short. The
  old driver file now stays in place.

<!-- #endif -->

## v20261129 - 2026-11-29

### Added

- Added the ControlByWeb driver for ControlByWeb I/O modules and WebRelays
- Added support for the 400 Series, the current and older WebRelays and the
  numbered models
- Added a Control4 connection for each relay, input and temperature or humidity
  sensor, named as on the module
- Added relay control from programming, with on, off, toggle and timed pulses
- Added a variable for each reading, ready for conditionals
- Added an optional secure connection to the module
  <!-- #ifdef DRIVERCENTRAL -->
- Added a Support Code property, Cloud Monitoring and a Diagnostics Snapshot
  action
  <!-- #endif -->
