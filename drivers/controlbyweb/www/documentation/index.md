<!-- Copyright 2026 Finite Labs, LLC. All rights reserved. -->

<style>
@media print {
   .noprint {
      visibility: hidden;
      display: none;
   }
   * {
        -webkit-print-color-adjust: exact;
        print-color-adjust: exact;
    }
}
</style>

<img alt="ControlByWeb" src="./images/header.png" width="500"/>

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
longer reports its point. A connection with a device bound to it is kept, so the
binding is still there when the module reports the point again.

The driver installs over the earlier ControlByWeb driver in place. Its
connections, the devices bound to them, its variables and the programming on
them, and its settings all carry over.

# <span style="color:#004e7c">Index</span>

<div style="font-size: small">

- [System Requirements](#system-requirements)
- [Features](#features)
- [Compatibility](#compatibility)
- [Installer Setup](#installer-setup)
  <!-- #ifdef DRIVERCENTRAL -->
  - [DriverCentral Cloud Setup](#drivercentral-cloud-setup)
  <!-- #endif -->
  - [Driver Installation](#driver-installation)
  - [Updating from the earlier ControlByWeb driver](#updating-from-the-earlier-controlbyweb-driver)
  - [Driver Setup](#driver-setup)
    - [Driver Properties](#driver-properties)
      - [Cloud Settings](#cloud-settings)
      - [Driver Settings](#driver-settings)
      - [Module Settings](#module-settings)
    - [Driver Actions](#driver-actions)
  - [Connections](#connections)
  - [Programming Reference](#programming-reference)
  <!-- #ifdef DRIVERCENTRAL -->
- [Developer Information](#developer-information)

<!-- #endif -->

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
- Installs over the earlier ControlByWeb driver and keeps its connections,
  variables and settings

# <span style="color:#004e7c">Compatibility</span>

The driver works with these models:

| Model               | Type                             |
| ------------------- | -------------------------------- |
| X-401               | Relays, inputs and sensors       |
| X-405               | Temperature and humidity sensors |
| X-410               | Relays, inputs and a sensor      |
| X-412               | Relays and analog inputs         |
| X-417               | Analog outputs                   |
| X-418               | Analog inputs                    |
| X-420               | Digital I/O                      |
| X-400 expansion     | Relays and inputs                |
| WebRelay            | A relay and an input             |
| WebRelay-10 Plus    | Relays and inputs                |
| XW-210-I            | A relay, an input and sensors    |
| WebRelay (original) | A relay and an input             |

# <span style="color:#004e7c">Installer Setup</span>

> ⚠️ Add one **ControlByWeb** driver per module, and give each module a DHCP
> reservation in the router, or a fixed address, so its address does not change.

<!-- #ifdef DRIVERCENTRAL -->

## DriverCentral Cloud Setup

> If you already have the
> [DriverCentral Cloud driver](https://drivercentral.io/platforms/control4-drivers/utility/drivercentral-cloud-driver/)
> installed in your project you can continue to
> [Driver Installation](#driver-installation).

This driver relies on the DriverCentral Cloud driver to manage licensing and
automatic updates. If you are new to using DriverCentral you can refer to their
[Cloud Driver](https://help.drivercentral.io/407519-Cloud-Driver) documentation
for setting it up.

<!-- #endif -->

## Driver Installation

<!-- #ifdef DRIVERCENTRAL -->

1. Download the latest `control4-controlbyweb.zip` from
   [DriverCentral](https://drivercentral.io/platforms/control4-drivers/utility/controlbyweb).

1. Extract and
   [install](https://www.control4.com/help/c4/software/cpro/dealer-composer-help/content/composerpro_userguide/adding_drivers_manually.htm)
   the `.c4z` file.

1. Use the "Search" tab to find the "ControlByWeb" driver and add it to the
   project.

1. Select the newly added driver in the "System Design" tab. The `Cloud Status`
   reflects the license state: `License Activated` if you have purchased a
   license, otherwise `Trial Running` and the remaining trial time.

1. You can refresh the license status by selecting the "DriverCentral Cloud"
   driver in the "System Design" tab and running its "Check Drivers" action.
   <br><img alt="Check Drivers" src="./images/check-drivers.png" width="300"/>

1. Set [`IP Address`](#ip-address) to the module's address, and
   [`Username`](#username) and [`Password`](#password) to its login.

1. After a few moments [`Driver Status`](#driver-status-read-only) shows
   `Connected` and the module's connections appear in the "Connections" tab.

<!-- #else -->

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

<!-- #endif -->

If it does not connect, check the address opens the module's own page in a
browser on the same network, then set
[`Log Mode`](#log-mode--off--print--log--print-and-log-) to `Print` and check
the Lua output window.

## Updating from the earlier ControlByWeb driver

The driver replaces the earlier ControlByWeb driver of the same name. Update it
in Composer as any driver is updated, or let the earlier driver's Automatic
Updates install it. Each module's connections and the devices bound to them, its
variables and the programming that uses them, and its IP Address, Username and
Password all stay as they were.

## Driver Setup

### Driver Properties

#### Cloud Settings

<!-- #ifdef DRIVERCENTRAL -->

##### Cloud Status (read-only)

Displays the DriverCentral cloud license status.

<!-- #endif -->

##### Automatic Updates \[ Off | **_On_** \]

Turns automatic driver updates on or off. Changing it on one ControlByWeb driver
changes it on all of them.

<!-- #ifndef DRIVERCENTRAL -->

##### Update Channel \[ **_Production_** | Prerelease \]

Selects which releases the driver installs: `Production` installs releases only,
and `Prerelease` also installs test builds. Changing it on one ControlByWeb
driver changes it on all of them.

<!-- #endif -->

#### Driver Settings

##### Driver Status (read-only)

Displays the state of the connection:

- `Connected`: the module answers.
- `Connecting`: the driver is reaching the module.
- `Module not responding`: the module does not answer at the IP Address. With
  Use HTTPS On, check that HTTPS is turned on in the module's settings.
- `Wrong username or password (retry in 2 min)`: the module refused the Username
  and Password. The driver tries again every 2 minutes, and at once when a
  setting changes.
- `No secure connection to the module (retry in 2 min)`: with Use HTTPS On, the
  module answered but its certificate or secure connection failed. The driver
  tries again every 2 minutes, and at once when a setting changes. Set Use HTTPS
  to Off if it keeps failing.
- `The module reports no relays, inputs or sensors`: the module answers, but
  with nothing the driver shows. The driver keeps its connections and variables
  until the module reports them again.
- `Set the IP Address to the module's address`: no address is set.
  <!-- #ifdef DRIVERCENTRAL -->
- `No active license`: the driver has no active DriverCentral license, so it has
  stopped reading the module. Check `Cloud Status`, and refresh the license with
  the **DriverCentral Cloud** driver's **Check Drivers** action.
  <!-- #endif -->

##### Driver Version (read-only)

Displays the current version of the driver.

<!-- #ifdef DRIVERCENTRAL -->

##### Log Level \[ 0 - Fatal | 1 - Error | 2 - Warning | **_3 - Info_** | 4 - Debug \]

Sets the logging level. Default is `3 - Info`. While a Support Code has
Composer's Lua tab open, it also offers `5 - Trace` and `6 - Ultra`.

<!-- #else -->

##### Log Level \[ 0 - Fatal | 1 - Error | 2 - Warning | **_3 - Info_** | 4 - Debug | 5 - Trace | 6 - Ultra \]

Sets the logging level. Default is `3 - Info`.

<!-- #endif -->

##### Log Mode \[ **_Off_** | Print | Log | Print and Log \]

Sets the logging mode. Default is `Off`. It turns itself off after three hours.

<!-- #ifdef DRIVERCENTRAL -->

##### Support Code

Leave it blank unless Finite Labs support gives you a code: for an hour, it
opens Composer's Lua tab to this driver and adds `5 - Trace` and `6 - Ultra` to
Log Level.

##### Cloud Monitoring \[ Disabled | **_Enabled_** \]

When Enabled, the driver sends Finite Labs a short report once an hour, and a
report of each error it hits, at most 10 a minute, so problems in the driver can
be found and fixed. Set it to Disabled to send nothing.

A report holds the controller's MAC address and OS version, the driver's name,
version, device ID and DriverCentral license status, how much memory the driver
uses, and the sizes of its largest internal tables. An error report also holds
the error message and where in the driver it happened. Before a message is sent,
anything in it that looks like a password, token, key, network address or email
address is removed.

<!-- #endif -->

#### Module Settings

##### IP Address

Sets the module's address on the network: the address that opens the module's
own page in a browser. The driver connects to a new address as soon as it is
set.

##### Use HTTPS \[ **_Off_** | On \]

Turns the secure connection to the module on or off. When On, the driver reaches
the module over a secure connection, so its login and readings are encrypted on
the network. Default is `Off`. The module must have HTTPS turned on in its own
settings. The driver does not check the module's certificate, since a module's
certificate is not issued by a public authority.

##### Username

Sets the module's username. Default is `admin`. Leave the username and password
blank for a module without a login.

##### Password

Sets the module's password. Default is `webrelay`. The driver sends it in a
request header, never in the address.

##### Last Poll Time (read-only)

Displays when the driver last read the module.

##### Model Number (read-only)

Displays the module's model, or `N/A` until the module reports it.

##### Serial Number (read-only)

Displays the module's serial number, or `N/A` until the module reports it.

##### Firmware Revision (read-only)

Displays the module's firmware version, or `N/A` until the module reports it.

##### Onboard Timestamp (read-only)

Displays the time on the module's clock, in seconds.

### Driver Actions

<!-- #ifndef DRIVERCENTRAL -->

#### Update Drivers

Installs the latest release on the Update Channel from GitHub for every
ControlByWeb driver, regardless of the current version.

<!-- #endif -->

<!-- #ifdef DRIVERCENTRAL -->

#### Diagnostics Snapshot

Prints a report in the Lua output, and sends it to Finite Labs only while Cloud
Monitoring is Enabled.

<!-- #endif -->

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
time, and a digital I/O stays on for one second. A digital I/O's pulse still
ends on time after a Director restart or a driver update.

A humidity sensor shows its reading on its `Humidity N` connection and variable,
and gets no `Temperature N` connection. A sensor gets its connection at its
first reading. A temperature sensor with nothing plugged into its port keeps the
last temperature it read on its connection and its `Sensor N Temp` variable, and
a humidity sensor keeps its last humidity. While the module does not answer, a
device bound to a `Temperature N` or `Humidity N` connection is told its reading
is unavailable.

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

| Command              | Parameters               | Description                                                            |
| -------------------- | ------------------------ | ---------------------------------------------------------------------- |
| `Set Relay`          | Relay, State (On or Off) | Turns a relay or digital I/O on or off                                 |
| `Toggle Relay`       | Relay                    | Toggles a relay or digital I/O                                         |
| `Pulse Relay`        | Relay, Seconds           | Turns a relay or digital I/O on for the seconds given                  |
| `Pulse Relay If Off` | Relay, Seconds           | Pulses a relay or digital I/O only if it is off                        |
| `Set Register`       | Register, Value          | Sets a register to a number                                            |
| `Set Counter`        | Counter, Value           | Sets a counter to a number                                             |
| `Set Analog Output`  | Output, Value            | Sets an analog output to a number, in the unit the output is set up in |

A relay pulsed with no seconds stays on for the module's own pulse time, and a
digital I/O for one second. Seconds that are not a positive number are ignored,
with a warning in the log, and a pulse lasts at most a day. A command sent
before the driver first reads the module waits for that first reading. If the
module does not answer, the command is dropped and logged.

<!-- #ifdef DRIVERCENTRAL -->

# <span style="color:#004e7c">Developer Information</span>

<p align="center">
<img alt="Finite Labs" src="./images/finite-labs-logo.png" width="400"/>
</p>

Copyright © 2026 Finite Labs LLC

All information contained herein is, and remains the property of Finite Labs LLC
and its suppliers, if any. The intellectual and technical concepts contained
herein are proprietary to Finite Labs LLC and its suppliers and may be covered
by U.S. and Foreign Patents, patents in process, and are protected by trade
secret or copyright law. Dissemination of this information or reproduction of
this material is strictly forbidden unless prior written permission is obtained
from Finite Labs LLC. For the latest information, please visit
https://drivercentral.io/platforms/control4-drivers/utility/controlbyweb

<!-- #endif -->

# <span style="color:#004e7c">Support</span>

<!-- #ifdef DRIVERCENTRAL -->

If you have any questions or issues integrating this driver with Control4 or
ControlByWeb, you can contact us at
[%%SUPPORT_EMAIL%%](mailto:__SUPPORT_EMAIL__) or call/text us at
[%%SUPPORT_PHONE%%](tel:__SUPPORT_PHONE__).

<!-- #else -->

If you have any questions or issues integrating this driver with Control4, you
can file an issue on GitHub:

https://github.com/finitelabs/control4-controlbyweb/issues/new

<a href="https://www.buymeacoffee.com/derek.miller" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy Me A Coffee" style="height: 60px !important;width: 217px !important;" ></a>

<!-- #endif -->

<!-- #embed-changelog -->
