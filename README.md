# Orren

A small silver-haired knight who sits on a medieval ledge on your Mac desktop.

![Orren on his ledge, with a lantern, books, the date and time, and a message](docs/orren.png)

## What he does

- Looks around, blinks, swings his legs, checks his sword, stretches, whistles silently and dozes off
- Shows the time, battery warnings and, if you allow it, your calendar and reminders on the ledge
- Dances to the beat of whatever music is playing, if you allow it
- Chats with you in the voice of a dry, loyal knight, if you add your own Anthropic API key

Click him to chat. Click the ledge to see what's next. Drag him anywhere. Right-click him for everything else, including Quit.

## Install

You need macOS 14 or later. Dancing needs macOS 14.2. The app is built for Apple silicon and Intel, but has not been tested on an Intel Mac.

1. Download the `.dmg` file from Releases, open it and drag Orren into Applications.
2. Open Orren. macOS will say it can't verify him, because he isn't signed with a paid Apple developer certificate. Press **Done**.
3. Go to **System Settings > Privacy & Security**, scroll down and press **Open Anyway**.

## Cost and privacy

- Everything except chat is free. Chat uses your own [Anthropic API key](https://platform.claude.com/settings/keys), and Anthropic charges you for what you use. A Claude subscription doesn't cover it.
- Your key is kept in your Mac's keychain and sent only to Anthropic, along with what you type to him.
- Calendar, reminders and music stay on your Mac. He listens to music only to find the beat, and nothing is recorded.
- The microphone is used only when you press its button. If your Mac can't recognise speech by itself, Apple's speech service does it.

## Build it yourself

```sh
xcode-select --install   # once, if you don't have Apple's Command Line Tools
app/build.sh             # makes app/build/Orren.app
```

For chat with no API key and no cost, run `app/build.sh local` instead. He then answers with Apple's on-device model, which is private and works offline but knows less than Claude. It needs macOS 26 or later on Apple silicon, with Apple Intelligence turned on.

To change the 3D model, edit `model/build_orren_app.py` and export it with [Blender](https://www.blender.org) 5.3:

```sh
blender --background --python model/build_orren_app.py -- export
```

Orren is an independent project. It is not made or endorsed by Anthropic.
