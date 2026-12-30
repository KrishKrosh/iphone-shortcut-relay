# iPhone Shortcut Relay

Run shortcuts on a spare iPhone from any computer, and get the answer back.

```sh
curl -X POST "$RELAY/run/Battery%20level" -H "Authorization: Bearer $RELAY_KEY"
```
```json
{
  "output": "100",
  "shortcut": "Battery level"
}
```

Some things only an iPhone can do. If the Shortcuts app can do it, your scripts now can too. The phone does everything itself, so there's no server to run and no jailbreak.

This is also a **template**: [iphone-imessage-relay](https://github.com/KrishKrosh/iphone-imessage-relay) is built on it. See [Build your own](#build-your-own).

<p align="center">
  <img src="docs/app-resting.png" width="24%" alt="The black screen the app shows most of the time, with one small line saying Relay is on">
  <img src="docs/app-on.png" width="24%" alt="The app showing On, with a closed switch between Computer and Shortcuts">
  <img src="docs/app-choose.png" width="24%" alt="The list of shortcuts, each with a switch, where you choose what your computer may run">
  <img src="docs/app-trouble.png" width="24%" alt="The app showing No Tailscale, with the wire cut on the computer side">
</p>

## How it works

```mermaid
flowchart LR
  A[Your computer] -- HTTP over Tailscale --> B[Shortcut Relay app]
  subgraph iPhone
    B -- notification --> C[Its own shortcut]
    C -- runs --> D[Your shortcut]
    C -- answer --> B
  end
```

1. Your computer sends a request to the app, which stays open on the iPhone.
2. The app posts a notification to its own phone. iOS 27 can start a shortcut when a notification arrives, so it runs in the background while the app stays on screen.
3. That shortcut runs the one you asked for, and hands its output back to the app.

A simple shortcut answers in about half a second, or a second and a half when requests come one right after another.

## What to use it for

- **Apps that have Shortcuts actions but no API you can reach.** Look through the action list in the Shortcuts app to see what yours offer.
- **Apple Home, Reminders, Notes and Calendar** from Linux or Windows.
- **Apple Health**, if the data is on that phone.
- **Making the phone speak or play a sound** when a long job finishes.

Actions that open an app or ask a question need someone at the phone, so they don't work well here. The phone's location, camera and sensors are about wherever it is sitting.

## What you need

- **A spare iPhone** on iOS 27 that can stay plugged in
- **A Mac with Xcode**, only to put the app on the phone
- **A free [Tailscale](https://tailscale.com) account**, so your computer can reach the phone from anywhere

## Setup

### 1. Set up Tailscale

Tailscale gives each of your devices a private address that only your other devices can reach.

1. On your computer, [install Tailscale](https://tailscale.com/download) and sign in.
2. On the iPhone, install [Tailscale from the App Store](https://apps.apple.com/app/tailscale/id1470499037) and sign in to **the same account**. Tap **Allow** when iOS asks to add a VPN.
3. Check that both show as connected in the Tailscale app.
4. Recommended: on the [Machines page](https://login.tailscale.com/admin/machines), open the iPhone's **⋯** menu and choose **Disable key expiry**. Otherwise the phone has to sign in again every few months.

### 2. Put the app on the phone

1. Get the code: `git clone https://github.com/KrishKrosh/iphone-shortcut-relay.git`
2. Open `ios/Relay.xcodeproj` in Xcode.
3. Under **Signing & Capabilities** for the Relay target, pick your team and change the bundle identifier to something of your own, such as `com.yourname.relay`.
4. Plug in the phone, choose it at the top of the window, and press **Run**.

With a free Apple account the app stops opening after 7 days, and you have to run it from Xcode again. A paid developer account makes that a year.

### 3. Follow the steps in the app

1. **Connect Tailscale.** You've done this, so it shows the phone's address. Tap **Continue**.
2. **Add the shortcut.** Tap **Get the shortcut** and allow notifications. Tap **Download** in Safari, open the file, and tap **Add Shortcut**. Then, on the card that starts **When I receive a notification from**:
   - tap the app name and pick **Shortcut Relay**, because your copy has its own bundle identifier
   - tap the arrow and turn on **Enabled**
3. **Connect your computer.** The app shows two `export` lines: the phone's address, and a key that lets you in. Send them to your computer, then tap **Turn on Relay**.
4. **Choose shortcuts.** Switch on the ones your computer may run. All of them start switched off.

### 4. Try it

In the Shortcuts app, make a shortcut called `Battery level` with two actions: **Get Battery Level**, then **Stop and Output** with the battery level in it. In Shortcut Relay's settings, tap **Look for new shortcuts** and switch it on.

On your computer, paste the two `export` lines into a terminal, then run it:

```sh
curl -X POST "$RELAY/run/Battery%20level" -H "Authorization: Bearer $RELAY_KEY"
```

`export` lasts until you close the terminal window. To keep both lines for good, add them to `~/.zshrc` on a Mac, or `~/.bashrc` on most Linux computers.

That's it. Leave the phone plugged in with the app open.

## API

Every request needs the header `Authorization: Bearer <key>`. Errors come back as `{"error": "…"}` with a matching status code. Requests are handled one at a time, in order.

### `POST /run/<name>`

Runs a shortcut that is switched on. Write spaces in the name as `%20`. Whatever you send as the body arrives in the shortcut as **Shortcut Input**, and what it passes to **Stop and Output** comes back as `output`. Both are text.

```sh
curl "$RELAY/run/Log%20weight" -H "Authorization: Bearer $RELAY_KEY" -d "72.5"
```

| Status | Meaning |
|---|---|
| `200` | It ran |
| `403` | That shortcut isn't switched on, or doesn't exist |
| `503`, `504` | The error says which: it wasn't run, or it **may have run**. Check before trying again |

A request is handed to the phone once and never retried, so nothing runs twice.

### `GET /shortcuts`

Lists the shortcuts that are switched on.

### `GET /status`

Shows whether the relay is on, when it last answered a request, and its last problem.

## The phone's screen

After 15 seconds the app goes black except for one small line, which moves so it doesn't burn in. Tap to wake it.

| Screen | Meaning |
|---|---|
| Black, small green dot | Working normally |
| Green, **On** | The same, after you tap |
| Yellow, **No Tailscale** | Open the Tailscale app and connect |
| Yellow, **Stuck** | The last request failed. The reason is shown underneath |
| White or black, **Off** | Turned off. Nothing runs |

## If something goes wrong

- **`curl` can't connect:** the app has to be open on screen, because iOS pauses other apps. Also check that Tailscale is connected on both devices.
- **"The shortcut did not start":** in the Shortcuts app, open **Automation** and check that the one for Shortcut Relay is there and turned on. Edit it to check that it says **notification from Shortcut Relay**.
- **"The shortcut started but did not finish":** look at the phone. iOS may be asking a question, so choose **Always Allow**.
- **After the phone restarts:** unlock it, check Tailscale, and open the app.

## Limits

- Input and output are text only.
- iOS doesn't tell the app when a shortcut fails. It waits two minutes for an answer, and later requests wait behind it.
- Only one relay app can be open at a time, because iOS pauses the others.

## Security

- **Anyone with the key can run the shortcuts you switched on.** A shortcut can do anything your phone can, even pay someone, so only switch on ones you'd be fine with that person running. You can replace the key in the app's settings.
- **Only your Tailscale devices can connect.** The app refuses everyone else, including others on the same Wi-Fi. The connection is plain `http` because Tailscale already encrypts it.
- **Nothing is stored.** The app passes each answer along and forgets it.
- **The phone stays unlocked** with your Apple account on it, so keep it somewhere safe.

## Build your own

Make a relay for one job, with its own requests, like [iphone-imessage-relay](https://github.com/KrishKrosh/iphone-imessage-relay) does for messages.

1. Choose **Use this template** at the top of this page.
2. In [`ios/Relay/Product.swift`](ios/Relay/Product.swift), change the name, colour and port, and write your requests in `answer`. Each one calls `relay.run` with a `kind` and some fields.
3. In [`shortcut/build.py`](shortcut/build.py), change the name, bundle identifier and port to match, and add a branch to `work()` for each `kind`. Run it to build and sign the shortcut.
4. Change the app's name in `ios/Relay/Info.plist` and its bundle identifier in Xcode.

Everything else can stay as it is: the web server, one-time codes, setup and screens.

To find out how iOS writes an action, use it in a shortcut, share that shortcut as a file, and run `python3 shortcut/read.py "My shortcut.shortcut"`.

## Status

Early, and not affiliated with Apple. Tested on an iPhone 12 Pro with iOS 27.3.1. Not tested yet: running for days unattended, and other iPhones.

## Development

```sh
cd ios && xcodebuild -scheme Relay -destination 'platform=iOS Simulator,name=iPhone 17' test
python3 shortcut/build.py    # rebuilds and signs the shortcut; needs a Mac
```

## License

[MIT](LICENSE)
