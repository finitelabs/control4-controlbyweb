<p><img src="https://drivercentral.io/images/companies/61/ControlByWeb/facts-strip-2400x136.png?1795920548778" alt="" width="1200" height="68" /></p>

## Overview

*This software is neither affiliated with nor endorsed by either Control4 or
ControlByWeb.*

Bring ControlByWeb I/O modules and WebRelays into Control4. Each relay, input,
digital I/O, temperature sensor and humidity sensor the module reports becomes a
Control4 connection, and each reading becomes a variable for Control4
programming. There is nothing to set up per point.

The driver talks to the module on the local network, with no cloud and no extra
hub. It installs over the earlier ControlByWeb driver in place and keeps its
connections, the devices bound to them, its variables, the programming that uses
them and its settings.

## Features

- Relay and digital I/O connections that any bound driver can turn on, off,
  toggle or pulse for a set time
- Input, temperature and humidity connections for the module's contacts and
  sensors
- A variable for each reading the module reports, ready for Control4 programming
- Programming commands to set, toggle and pulse relays, to pulse a relay only if
  it is off, and to set registers, counters and analog outputs
- New connections and the commands' lists take the names set on the module
- Installs over the earlier ControlByWeb driver and keeps its connections,
  variables, programming and settings
- An optional secure connection to the module

## System requirements

- Control4 OS 3.3 or later
- A ControlByWeb module on a network the Control4 controller can reach, with a
  DHCP reservation or a fixed address

## Compatibility

The driver works with the 400 Series and current WebRelays, the older numbered
models and the original WebRelay.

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

The driver reads each module at the rate the module recommends.
