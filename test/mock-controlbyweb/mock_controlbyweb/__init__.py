"""Mock ControlByWeb modules for driver tests.

Each instance answers a module's local HTTP API on its own port (and optionally HTTPS on a
second port) the way its profile's API generation does:

  400       400 Series firmware: state.xml/.json, customState.xml/.json, diagnostics.xml/.json,
            relayN, digitalInputN, digitalION, oneWireSensorN, analogInputN, analogOutputN, registerN, countN,
            onTimeN, totalOnTimeN, frequencyN, frequencyInput, vin, utcTime, timezoneOffset.
  numbered  the older numbered models (WebRelay Wireless, legacy WebRelay-10, WebRelay-Quad): relayNstate,
            inputNstate, sensorN or sensorNtemp, units, alarms, extvarN, hightimeN.
  original  the original single WebRelay: relaystate, inputstate, rebootstate, totalreboots.

Profile schema (profiles/*.json, one module each):

  model             modelNumber (400) or a label for the listing.
  api               "400", "numbered" or "original".
  headerless        true when state.xml is answered without HTTP headers, and stateFull.xml with them.
  firmware          firmwareRevision; relay modes 3 and 7 need 3.13.7.8 or later.
  serial            serialNumber.
  timezone_offset   seconds, 400 only.
  min_rec_refresh   seconds, state.json's minRecRefresh (400 only).
  pulse_duration    each relay's configured pulse time in seconds (default 1).
  io                the state page in order: [tag, value]. A value of null on utcTime or time
                    is the clock.
  names             400 only: tag -> the camel-cased name customState shows.
  units             400 only: tag -> the unit showUnits=1 appends ("F", "C", "%", "V").
  diagnostics       numbered only: {flag: value} served by diagnostics.xml, cleared by flag=0.
  diagnostics_xml   false when the model has no diagnostics page.
"""
