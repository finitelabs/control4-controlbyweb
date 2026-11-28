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

## Unreleased

### Added

- Added the ControlByWeb driver, which installs over the earlier ControlByWeb
  driver and keeps its connections, variables and settings
- Added support for the 400 Series and current WebRelays, the older numbered
  models and the original WebRelay
- Added a connection for each relay, input, digital I/O, temperature sensor and
  humidity sensor the module reports
- Added relay on, off, toggle and pulse commands, with a pulse lasting the time
  it is sent with
- Added a variable for each reading the module reports, there from the moment
  the driver starts
- Added polling at the rate the module recommends
- Added programming commands to set, toggle and pulse relays, to pulse a relay
  only if it is off, and to set registers, counters and analog outputs
- Added the names set on the module to new connections and to the commands'
  lists
- Added a Push connection mode, which takes each change a 400 Series module
  sends through its Remote Services, tries once to turn Remote Services on, and
  otherwise shows what to set on the module
  <!-- #ifdef DRIVERCENTRAL -->
- Added a Support Code property, a Cloud Monitoring property, Enabled by
  default, and a Diagnostics Snapshot action
  <!-- #endif -->
