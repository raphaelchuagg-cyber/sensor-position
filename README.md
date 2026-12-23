# Sensor Position

A small Windows app that gives your mouse a **different sensitivity for left, right, up and down**, and imitates **moving the sensor** forward, back or sideways. It works through [Raw Accel](https://github.com/RawAccelOfficial/rawaccel), so you can try both on the mouse you already have.

![Direction DPI tab](images/direction-dpi.png)

> **Early version.** The maths is checked against the Raw Accel engine, but the app has had very little use in real games. Please report what works and what does not.

## What it does

- **Direction DPI:** set a "feels like" DPI for left, right, up and down, from half to double your mouse DPI. Pull the dial like a joystick (that way gets faster, the opposite way slower), drag one end to change only that direction, or type the numbers. The diagonals are a mix of the two sides next to them.
- **Flick test:** 40 quick flicks, then it suggests numbers based on where you land too far or too short.
- **Sensor position:** drag a dot on a picture of the mouse to imitate a sensor that sits somewhere else.
- **Try it / Turn all off:** switch back and forth to compare. Nothing changes until you press a button.

![Sensor position tab](images/sensor-position.png)

## Install

1. Download [Raw Accel](https://github.com/RawAccelOfficial/rawaccel/releases/latest) (made with version 1.7). Before unzipping, right-click the zip, choose **Properties**, tick **Unblock** and press OK. Then unzip it, run `installer.exe`, and restart Windows.
2. Open `rawaccel.exe` once and press **Apply**, so that it creates its settings file.
3. On this page press **Code**, then **Download ZIP**, and unzip it anywhere.
4. Double-click `Start Sensor Position.vbs`. If the app cannot find Raw Accel, press **Choose Raw Accel folder...**.

Windows may warn you because the file came from the internet. The whole app is one readable script, `SensorPosition.ps1`, so you can check it first.

## Use it

1. Open **Direction DPI** and type the DPI your mouse is really set to.
2. Pull the dial, type your own numbers, or run the **Flick test**.
3. Press **Try it**. This lasts until you restart Windows.
4. Press **Keep after restart** if you like it.

## Good to know

- It changes five Raw Accel values: Output DPI, Y/X ratio, left/right ratio, up/down ratio and rotation. Your acceleration curve is left alone.
- **Turn all off** puts those five values back to Raw Accel's neutral ones (Output DPI 1000, ratios 1, rotation 0). If you had your own values there, the first **Keep after restart** saves a copy of your settings as `settings.before-sensor-app.json` in the Raw Accel folder.
- It applies to every mouse on Raw Accel's first profile.
- The flick test runs at Windows pointer speed, not your game sensitivity. Treat its numbers as a starting point.
- The sensor shift suits wrist aiming only. Mice have no gyroscope for this, so it is not a true sensor move.
- **Anti-cheat:** Raw Accel is a separate driver. Check the rules of your game before you use it. You use this at your own risk.

## Uninstall

Press **Turn all off** and **Stop keeping**, then delete the folder. If you let the app add `Raw Accel settings` to your Startup folder, delete that too.

## Credits

Built with AI help (Claude and Antigravity). Not made by or connected to Raw Accel. The idea of per-direction sensitivity is known from Corsair's PureVector mice.

Other tools for per-direction sensitivity: [FlickTune](https://github.com/kicedz/flicktune-releases), [omnisens](https://github.com/zxpeng2007/omnisens), [Octant](https://github.com/shj10pila/Octant) and [MRD-Accel](https://github.com/0o0MRD0o0/MRD-Accel).

## Support

I'm a broke student and can't afford more mice. If this app helps you, you can [leave a tip on Ko-fi](https://ko-fi.com/ralphchuabh). Tips go towards buying mice to try the app on. It is optional, and the app stays free either way.

## Licence

[PolyForm Noncommercial 1.0.0](LICENSE.md). You can use, change and share it for free for any noncommercial purpose, as long as you pass on the licence and its Required Notice line. Selling it is not allowed.

Raw Accel is not included here and has its own licence.
