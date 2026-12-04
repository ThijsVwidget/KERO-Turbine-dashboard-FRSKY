# KERO — turbine dashboard for FrSky Ethos

Everything your turbine is doing, on one screen you can actually read in
the air.

Your ECU already sends a stream of numbers to the radio. KERO turns them
into something you can take in at a glance: how hard the engine is
working, how hot it is running, how much fuel is left and how many minutes
that still buys you. Green is fine, amber means look, red means act — so
you can check the engine without taking your eyes off the model for longer
than a blink.

![The ENGINE page](docs/images/glass-engine.png)

It is one file. Copy it to your radio and you are done — no images to
install, no extra folders, nothing that can fall out of step.

---

## The four pages

Swipe the tabs at the bottom, use PAGE UP / PAGE DOWN, or wire a switch to
flip through them. Everything you see below is one moment in the same
flight: tank down to 280 ml, just into the amber, with one caution showing.

### ENGINE — your main page

The four things that matter, each on its own bar with the safe, warning and
danger zones already painted in. You are not reading numbers and working
out whether they are good; you are looking at where the pointer sits. On the
right, how long the fuel on board will still last.

![The ENGINE page](docs/images/glass-engine.png)

### FUEL — how long can I stay up

The tank across the full width, with your reserve marked in red so you can
see how close you are to it. Underneath: how fast you are burning, how much
is gone, how many minutes are left, and how hard the pump is working. The
little graph tracks your burn over the last minute, so you can watch it
climb as you open the throttle.

![The FUEL page](docs/images/glass-fuel.png)

### SYSTEM — is everything still healthy

Your ECU and receiver packs against the points where they get worrying, plus
how good the radio link is, whether telemetry is still arriving, and how
many of your sensors are actually reporting. It also keeps score across
flights: total run time, how many starts, and the last fault it saw.

![The SYSTEM page](docs/images/glass-system.png)

### ALERTS — what did I miss

Anything out of order shows up here, colour coded by how much it matters,
with the reason spelled out. One button acknowledges the lot. Underneath is
the history, so after landing you can see that the EGT spiked for twelve
seconds while you were busy flying.

![The ALERTS page](docs/images/glass-alerts.png)

> **About the pictures:** these are drawings of the layout, not photographs
> of a radio screen. Ethos uses its own font sizes, so the real thing looks
> very slightly different.

---

## What it does

- **Gauges** — RPM as % of full scale, EGT, fuel, pump voltage, each with
  user-set amber and red bands that stay visible when you are below them.
- **Fuel** — integrates pump voltage over time, or reads a real tank sensor
  if you have one. Shows ml remaining, flow and endurance.
- **ECU status** — decodes the Swiwin status code into readable text, colour
  coded by phase.
- **Alerts** — EGT, RPM, fuel, ECU battery, RX battery, link and
  telemetry loss, each with severity, a hold time to suppress noise, and a
  history of what cleared.
- **Engine cut detection** — RPM drops below a threshold while running,
  with sound and haptic.
- **Published sensor** — the fuel percentage is exposed as a normal Ethos
  telemetry sensor, so logs, voice alerts and logical switches can use it.
- **Persistent counters** — total run time, number of starts and
  last fault, kept in a text file next to the script.

---

## Requirements

- A colour FrSky radio running Ethos.
- A turbine ECU that sends telemetry to the receiver. Developed against a
  **Swiwin SW80B** with the ECU on S.Port directly, no gateway module.
- Ethos 26.1 and later use `sensor:rawValue()` for the published fuel
  sensor, earlier versions use `sensor:value()`. The script picks the right
  one from the firmware version.

Developed and flown on an **X20R**. Other radios should work — the layout
scales from a 784×400 reference — but are untested.

---

## Install

Copy the `KERO` folder from `scripts/` to the **scripts folder on your
radio**:

```
/scripts/
    KERO/
        main.lua
        alert-engine-cut.wav
        alert-fuel-low.wav
```

Three things that will cost you an evening if you get them wrong:

**One folder level, no deeper.** Ethos opens each folder directly under
`/scripts` and looks for `main.lua` there. `/scripts/KERO/KERO/main.lua`
is silently ignored.

**The file must be called `main.lua`.** A script in a subfolder has to use
that exact name. A single-file script placed directly in `/scripts` can be
named anything, but this one is in a folder.

**Put it where your other scripts already are.** On radios with large
internal storage the scripts folder lives on the internal drive; on others
it is on the SD card. If you already have working scripts, put this one
beside them.

Then power cycle the radio — Ethos only scans `/scripts` at boot — and add
it under **Model → Screens → new screen → Full screen**, where it appears as
**KERO Turbine**.

If the widget does not appear in the list, the script failed its boot-time
syntax check and Ethos says nothing. Check **System → Debug**.

### Renaming the folder

The script reads its sounds and writes its counters by absolute path, so if
you rename the folder, change one line near the top:

```lua
local SCRIPT_DIR = "/scripts/KERO/"
```

### Sounds

Two WAV files, 16-bit PCM mono. They are optional: the calls are wrapped in
`pcall`, so missing files cost you the sound and nothing else. Supply your
own if you prefer — keep the filenames, or change them next to
`SCRIPT_DIR`.

Keep **Engine cut repeat** longer than your engine-cut sound, or the next
repeat starts while the previous one is still playing.

---

## Sensor setup

Open the widget settings (long press on the screen) and assign the sensors
under **Sensors**.

**Swiwin does not use the same telemetry slots as most other ECUs.** ECU
voltage is in the VFAS slot and pump voltage is in the Current slot, not in
ADC3 and ADC4:

| Widget field | What it is | Swiwin slot | Required |
|---|---|---|---|
| RPM sensor | turbine RPM | `RPM` | yes |
| Temp 1 (EGT) | exhaust gas temperature | `Temp 1` | yes |
| Temp 2 (ECU status) | ECU state code | `Temp 2` | yes |
| ADC 3 / VFAS (ECU volts) | ECU battery | `VFAS` | recommended |
| ADC 4 / Current (pump PW) | pump voltage | `Current` | yes |
| DIY 1 (fuel, optional) | real tank contents | — | no |
| Current sensor | current draw | — | no |
| Consumption sensor | mAh used | — | no |
| RSSI 1 | link quality | `RSSI` | recommended |
| Rx battery 1 | receiver pack | `RxBt` | recommended |

Because pump voltage occupies the Current slot, the **AMP** field stays
blank unless you have a separate current sensor.

---

## Configuration

### Gauge limits

The five values that make the gauges mean something. Fill these in from your
own turbine's documentation — the defaults are placeholders.

| Setting | Default | Notes |
|---|---|---|
| Max RPM (full scale) | 160000 | Your turbine's maximum. SW80B is 155000. |
| RPM amber from | 92 % | Fraction of full scale where amber starts. |
| Max EGT (full scale) | 900 °C | End of the EGT scale, a little above your red line. |
| EGT amber from | 700 °C | Warning threshold. |
| EGT red from | 800 °C | Alarm threshold. |

Amber is clamped below red automatically, so you cannot end up with a red
band outside the scale.

### Fuel

| Setting | Default | Notes |
|---|---|---|
| Tank size | 2000 ml | |
| Fuel factor | 60 ml/min/V | Needs calibrating, see below. |
| Low fuel alert | 150 ml | Reserve at which the warning starts. |
| Low fuel repeat | 10 s | |
| Engine cut RPM | 250 ×100 | Below this the turbine counts as stopped. |
| Engine cut repeat | 8 s | Keep above the length of your sound file. |
| Fuel reset switch | — | Resets the tank to full after refuelling. |

### Alert thresholds

| Setting | Default |
|---|---|
| Pump full scale / amber / red | 6.0 / 5.0 / 5.6 V |
| Battery scale max | 9.0 V |
| ECU batt low / critical | 7.0 / 6.0 V |
| RX batt low / critical | 7.0 / 6.0 V |
| Link low (RSSI) | 45 |

---

## Calibrating the fuel factor

Without a real tank sensor, fuel is estimated from pump voltage × time. That
relationship is specific to your pump, lines and fuel, so the factor has to
be measured once:

1. Fill the tank and note the amount.
2. Fly.
3. Note how much you need to refill, and the run time from the FLIGHT timer.
4. Estimate the average pump voltage from the PUMP reading in cruise.

```
fuel factor = refilled ml / (run minutes × average pump volts)
```

For a Swiwin SW80B the published figure is 270 g/min at full throttle —
roughly 337 ml/min with kerosene, which over about 5.5 V of pump voltage
lands near 60 ml/min/V. That is a starting point, not a result.

Repeat after changing the pump, the lines or the fuel.

---

## ECU status codes

The Swiwin table is taken from Swiwin's own **ZK-Protocol V1.2**: engine
states from appendix 1, error codes from appendix 2.

| Code | Text | Class |
|---|---|---|
| 0–1 | STOP, STANDBY | idle |
| 2–5 | IGNITION LO, IGNITION, PREHEAT, FUEL RAMP | start |
| 6–8 | LEARN MAX / MIN / IDLE | start |
| 9, 11 | RUN IDLE, RUNNING | run |
| 10 | PUMP LIMIT | caution |
| 12–13 | COOLING, RESTART | cool / start |
| 14–19 | the ECU test functions, PURGE AIR | idle |
| 21–38 | the appendix 2 error list | fault |

> **Unverified:** the ZK document describes the *serial* port, where engine
> state and error code are two separate fields. Over S.Port they arrive as
> one number, and this code assumes errors start at 20. Turn on **Show raw
> status code** to check the numbers against your own ECU before trusting
> the fault names. If your ECU is not a Swiwin, fill in
> `STATUS_TABLES.generic` from its manual and pick *Generic* under **ECU
> type**.

---

## The published fuel sensor

With **Publish fuel % as sensor** on, the widget creates an Ethos DIY
telemetry sensor called `KeroFuel` (appId `0x52A0`) carrying the fuel
percentage. It then appears in your telemetry list like any other sensor and
can drive logs, voice alerts and logical switches.

Two things worth knowing: the sensor is written into your **model file** and
stays there if you later remove the widget, and the value is re-sent every
two seconds even when unchanged, because Ethos marks a sensor as lost after
four seconds of silence.

Change `FUEL_APPID` near the top if `0x52A0` collides with something else on
your model.

---

## Known limitations

- **Only the Swiwin status table is filled in.** `STATUS_TABLES.generic` is
  a stub.
- **The S.Port error-code offset is an assumption** — see above.
- **Fonts are approximated.** The layouts were drawn at specific pixel
  sizes; Ethos has a handful of fixed steps. Centre numerals shrink
  automatically to fit inside the gauge ring.
- **The arc gauges build up over a few seconds** after boot. Ethos caps Lua
  instructions per callback, so the tick geometry is rasterised a couple of
  ticks per cycle and cached; dots stand in meanwhile.
- **The fuel factor needs calibrating** on any setup, as with any
  pump-voltage integration.

---

## Credits and provenance

This widget is original work. It was **not** derived from any other Ethos
turbine widget, and no compiled script was decompiled or reverse-engineered
to build it.

Where it overlaps with existing work, and why:

- **The sensor slot mapping** — which S.Port slot carries EGT, status, ECU
  volts and pump voltage — is factual information about the protocol and the
  ECU. The Swiwin and Enjet exceptions were confirmed against the sensor
  configuration spreadsheet that **Zavionix** publishes alongside their RDT
  widget. Credit where it is due: that table saved a lot of guesswork.
- **The Swiwin status codes** come from Swiwin's own ZK-Protocol document,
  not from any third-party implementation.
- **The published-sensor approach** follows the pattern used by the
  [Rotorflight Lua Ethos Suite](https://github.com/rotorflight/rotorflight-lua-ethos-suite),
  including the `value()` / `rawValue()` version gate and the two-second
  refresh, both of which are easy to get wrong.
- **The sound files** are original recordings and are not taken from any
  other project.

---

## Licence

MIT — see [LICENSE](LICENSE).
