<!-- Copyright 2026 Finite Labs, LLC. All rights reserved. -->

# <span style="color:#004e7c">ControlByWeb</span>

______________________________________________________________________

# <span style="color:#004e7c">Overview</span>

> DISCLAIMER: This software is neither affiliated with nor endorsed by either
> Control4 or ControlByWeb.

Integrate [ControlByWeb](https://controlbyweb.com) I/O modules and WebRelays
into Control4. The driver reads the module over the local network and shows each
relay, input, digital I/O, temperature sensor and humidity sensor the module
reports as a connection, and each of its readings as a variable for programming.
A relay or digital I/O connection takes relay commands from any driver bound to
it.

There is nothing to set up per point: the driver adds a connection or variable
for each point the module reports, and removes a connection when the module no
longer reports its point.

The driver installs over the earlier ControlByWeb driver in place. Its
connections, the devices bound to them, its variables and the programming on
them, and its settings all carry over.

# <span style="color:#004e7c">Index</span>

<div style="font-size: small">

- [System Requirements](#system-requirements)
- [Features](#features)
- [Installer Setup](#installer-setup)
  - [Driver Installation](#driver-installation)
  - [Instant updates from a 400 Series module](#instant-updates-from-a-400-series-module)
  - [Updating from the earlier ControlByWeb driver](#updating-from-the-earlier-controlbyweb-driver)
  - [Driver Setup](#driver-setup)
    - [Driver Properties](#driver-properties)
      - [Cloud Settings](#cloud-settings)
      - [Driver Settings](#driver-settings)
      - [Module Settings](#module-settings)
    - [Driver Actions](#driver-actions)
  - [Programming Reference](#programming-reference)
  - [Connections](#connections)
- [Support](#support)
- [Changelog](#changelog)

</div>

# <span style="color:#004e7c">System Requirements</span>

- Control4 OS 3.3 or later
- A ControlByWeb 400 Series module, WebRelay, older numbered module or original
  WebRelay, on a network the Control4 controller can reach

# <span style="color:#004e7c">Features</span>

- Works with the 400 Series and current WebRelays, the older numbered models and
  the original WebRelay
- A connection for each relay, input, digital I/O, temperature sensor and
  humidity sensor
- Relay commands from any bound driver: on, off, toggle, and a pulse for a set
  time
- A variable for each reading the module reports, for programming
- Programming commands for relays, registers, counters and analog outputs
- New connections named as on the module
- Polling at the rate the module recommends
- Instant updates from 400 Series modules that send their changes
- Installs over the earlier ControlByWeb driver and keeps its connections,
  variables and settings

# <span style="color:#004e7c">Installer Setup</span>

> ⚠️ Add one **ControlByWeb** driver per module, and give each module a DHCP
> reservation in the router, or a fixed address, so its address does not change.

## Driver Installation

1. Download the latest `control4-controlbyweb.zip` from
   [GitHub](https://github.com/finitelabs/control4-controlbyweb/releases/latest).

1. Extract and
   [install](https://www.control4.com/help/c4/software/cpro/dealer-composer-help/content/composerpro_userguide/adding_drivers_manually.htm)
   the `.c4z` file.

1. Use the "Search" tab to find the "ControlByWeb" driver and add it to the
   project.

1. Set [`IP Address`](#ip-address) to the module's address, and
   [`Username`](#username) and [`Password`](#password) to its login.

1. After a few moments [`Driver Status`](#driver-status-read-only) shows
   `Connected` and the module's connections appear in the "Connections" tab.

If it does not connect, check the address opens the module's own page in a
browser on the same network, then set
[`Log Mode`](#log-mode--off--print--log--print-and-log-) to `Print` and check
the Lua output window.

## Instant updates from a 400 Series module

The driver reads the module every few seconds. A 400 Series module can also send
each change the moment it happens, through its Remote Services setting.

Set [`Connection Mode`](#connection-mode--poll--push-) to `Push`. The driver
then tries once to turn on the module's Remote Services itself, with the
module's [`Username`](#username) and [`Password`](#password). It does this
through the module's own setup pages, which ControlByWeb does not publish for
other systems to use, so it may not work on every module. It leaves Remote
Services alone when the module already sends to another server, such as
ControlByWeb's cloud. Setting Connection Mode back to `Poll`, or deleting the
driver, sets Remote Services back as it was, only if the driver turned it on.

If the module has not connected two minutes later,
[`Push Status`](#push-status-read-only) shows
`Polling; turn on Remote Services on the module: server <address>, port <port>`
and the driver reads the module every few seconds as before. Turn it on by hand:

1. On the module's setup pages, open General Settings, then Advanced Network
   Settings, and find Remote Services.

1. Set Enable to Yes and Version to 1. Enter the server from Push Status in
   Server Name/IP Address and its port in Server Port. Leave Connection String
   blank.

1. Set Connection Interval, from 1 to 60 minutes. The module sends its state at
   that interval, and a shorter one reconnects sooner after the link drops.
   Press Submit.

Either way, to have each change sent at once:

1. On the Control/Logic tab, add a conditional task for the inputs and relays to
   watch, with the action Send Device State to Remote Service, so each change is
   sent at once.

Push Status shows `Receiving changes from the module` once the module connects.
The driver then reads the module less often, and still reads it in case a change
is missed. Each module needs its own Push Port, and the driver takes changes
only from the module at its IP Address, so [`IP Address`](#ip-address) must be
the module's numeric address, not a name.

## Updating from the earlier ControlByWeb driver

The driver replaces the earlier ControlByWeb driver of the same name. Update it
in Composer as any driver is updated, or let the earlier driver's Automatic
Updates install it. Each module's connections and the devices bound to them, its
variables and the programming that uses them, and its IP Address, Username and
Password all stay as they were.

## Driver Setup

### Driver Properties

#### Cloud Settings

##### Automatic Updates \[ Off | **_On_** \]

Turns automatic driver updates on or off. Changing it on one ControlByWeb driver
changes it on all of them.

##### Update Channel \[ **_Production_** | Prerelease \]

Selects which releases the driver installs: `Production` installs releases only,
and `Prerelease` also installs test builds.

#### Driver Settings

##### Driver Status (read-only)

Displays the state of the connection:

- `Connected`: the module answers.
- `Connecting`: the driver is reaching the module.
- `Module not responding`: the module does not answer at the IP Address.
- `Wrong username or password`: the module refused the Username and Password.
- `The module reports no relays, inputs or sensors`: the module answers, but
  with nothing the driver shows. The driver keeps its connections and variables
  until the module reports them again.
- `Set the IP Address to the module's address`: no address is set.

##### Driver Version (read-only)

Displays the current version of the driver.

##### Log Level \[ 0 - Fatal | 1 - Error | 2 - Warning | **_3 - Info_** | 4 - Debug | 5 - Trace | 6 - Ultra \]

Sets the logging level. Default is `3 - Info`.

##### Log Mode \[ **_Off_** | Print | Log | Print and Log \]

Sets the logging mode. Default is `Off`. It turns itself off after three hours.

#### Module Settings

##### IP Address

The module's address on the network.

##### Username

The module's username. Default is `admin`. Leave the username and password blank
for a module without a login.

##### Password

The module's password. Default is `webrelay`. The driver sends it in a request
header, never in the address.

##### Connection Mode \[ **_Poll_** | Push \]

`Poll` reads the module every few seconds. `Push` also takes each change a 400
Series module sends. See
[Instant updates from a 400 Series module](#instant-updates-from-a-400-series-module).

##### Push Port

The port the driver listens on for the module's changes, shown in `Push` mode.
Default is `9100`.

##### Push Address

The address the module sends its changes to, shown in `Push` mode. Leave it
blank to use the controller's own address. Set it when the module reaches the
controller at a different address.

##### Push Status (read-only)

Whether the module sends its changes:

- `Turning on the module's Remote Services`: the driver is setting the module to
  send its changes.
- `Waiting for the module on port N`: the driver listens, and the module has not
  connected yet.
- `Polling; turn on Remote Services on the module: server <address>, port <port>`:
  the driver could not turn it on, or the module did not connect. Set it on the
  module as in
  [Instant updates from a 400 Series module](#instant-updates-from-a-400-series-module).
- `Receiving changes from the module`: the module is connected and sends each
  change.
- `Starting on port N`: the driver is opening the port.
- `Port N is not available`: another driver uses the port. Set a different Push
  Port.
- `Needs the module's numeric IP Address`: IP Address is a name. Set it to the
  module's numeric address.
- `Off`: Connection Mode is `Poll`.

##### Last Poll Time (read-only)

When the driver last read the module.

##### Model Number (read-only)

The module's model, or `N/A` for a model that does not report it.

##### Serial Number (read-only)

The module's serial number, or `N/A` for a model that does not report it.

##### Firmware Revision (read-only)

The module's firmware version, or `N/A` for a model that does not report it.

##### Onboard Timestamp (read-only)

The time on the module's clock, in seconds.

### Driver Actions

#### Update Drivers

Installs the latest release on the Update Channel from GitHub for every
ControlByWeb driver, regardless of the current version.

## Programming Reference

### Variables

The driver adds a variable for each reading the module reports. `N` is the
point's number on the module.

| Variable              | Type    | Description                                       |
| --------------------- | ------- | ------------------------------------------------- |
| `Relay N State`       | Boolean | Whether the relay is on                           |
| `Input N State`       | Boolean | Whether the input is on                           |
| `Digital I/O N State` | Boolean | Whether the digital I/O is on                     |
| `Sensor N Temp`       | Number  | The temperature, in the unit the module is set to |
| `Humidity N`          | Number  | The humidity, in percent                          |
| `Sensor N Alarm`      | Boolean | Whether the sensor's alarm is on                  |
| `On Time N`           | Number  | How long the input has been on, in seconds        |
| `Total On Time N`     | Number  | How long the input has been on in all, in seconds |
| `Counter N`           | Number  | The counter's count                               |
| `Frequency N`         | Number  | The frequency input's reading                     |
| `Input N High Time`   | Number  | How long the input has been on                    |
| `Analog Input N`      | Number  | The analog input's reading                        |
| `Analog Output N`     | Number  | The analog output's setting                       |
| `Register N`          | String  | The register's value                              |
| `External Variable N` | Number  | The external variable's value                     |
| `Reboot State`        | Number  | The WebRelay's reboot state                       |
| `Total Reboots`       | Number  | How many reboots the WebRelay has made            |
| `Voltage Input`       | Number  | The module's supply voltage                       |
| `Frequency Input`     | Number  | The frequency input's reading                     |
| `Onboard Timestamp`   | Number  | The time on the module's clock, in seconds        |
| `Last Poll Time`      | String  | When the driver last read the module              |
| `Model Number`        | String  | The module's model                                |
| `Serial Number`       | String  | The module's serial number                        |
| `Firmware Revision`   | String  | The module's firmware version                     |

### Commands

Each command lists the points the module last reported, with the name set on the
module after the driver's name when it has one.

| Command              | Description                                                            |
| -------------------- | ---------------------------------------------------------------------- |
| `Set Relay`          | Turns a relay or digital I/O on or off                                 |
| `Toggle Relay`       | Toggles a relay or digital I/O                                         |
| `Pulse Relay`        | Turns a relay or digital I/O on for the seconds given                  |
| `Pulse Relay If Off` | Pulses a relay or digital I/O only if it is off                        |
| `Set Register`       | Sets a register to a number                                            |
| `Set Counter`        | Sets a counter to a number                                             |
| `Set Analog Output`  | Sets an analog output to a number, in the unit the output is set up in |

A relay pulsed with no seconds stays on for the module's own pulse time, and a
digital I/O for one second. Seconds that are not a positive number are ignored,
with a warning in the log, and a pulse lasts at most a day. A command sent
before the driver first reads the module runs once it does.

## Connections

The driver adds a connection for each point the module reports. `N` is the
point's number on the module.

| Connection      | Type                      | Description                                                                             |
| --------------- | ------------------------- | --------------------------------------------------------------------------------------- |
| `Relay N`       | Relay (provider)          | Shows the relay's state, and turns it on, off, toggles it or pulses it on command       |
| `Digital I/O N` | Relay (provider)          | Shows the digital I/O's state, and turns it on, off, toggles it or pulses it on command |
| `Input N`       | Contact sensor (provider) | Shows whether the input is on                                                           |
| `Temperature N` | Temperature (provider)    | Shows the sensor's temperature                                                          |
| `Humidity N`    | Humidity (provider)       | Shows the sensor's humidity                                                             |

A new connection takes the name set for its point on the module, and a
connection the project already has keeps its name. A relay pulsed with a time
stays on for that time. Without one, it stays on for the module's own pulse
time, and a digital I/O stays on for one second.

A humidity sensor shows its reading on its `Humidity N` connection and variable,
and gets no `Temperature N` connection. A sensor gets its connection at its
first reading. A temperature sensor with nothing plugged into its port keeps the
last temperature it read on its connection and its `Sensor N Temp` variable, and
a humidity sensor keeps its last humidity.

# <span style="color:#004e7c">Support</span>

If you have any questions or issues integrating this driver with Control4, you
can file an issue on GitHub:

https://github.com/finitelabs/control4-controlbyweb/issues/new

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
