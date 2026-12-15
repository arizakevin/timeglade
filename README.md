<img src="docs/icon.png" width="96" alt="Timeglade icon">

# Timeglade

A small, automatic time tracker for the Mac menu bar.

It’s a personal tool for seeing where your own time goes. It isn’t made for tracking employees or billing clients: there are no teams, timesheets or invoices.

Free and open source, for macOS 14 or later. No accounts and no analytics. [See it in action](https://www.chelonelabs.xyz/tools/timeglade).

## Install

1. Download [Timeglade.zip](https://github.com/arizakevin/timeglade/releases/latest/download/Timeglade.zip) and unzip it.
2. Move Timeglade to your Applications folder and open it.

Or with [Homebrew](https://brew.sh):

```bash
brew install --cask arizakevin/tap/timeglade
```

## Use

- **Click** the icon to see today, this week, this month or this year.
- **Switch tabs** to see your time by project, app, site or meeting, or your GitHub activity.
- **Use profiles** to keep work and personal time apart.
- **If you use Claude Code**, the time it works while you’re away is counted separately.

Timeglade asks for Accessibility access to read window titles, which is how it tells projects and sites apart. Without it, time is counted by app only. Private browser windows are never recorded, and your history stays on your Mac.

**Your project folders:** Timeglade looks in `~/Development`. If yours are somewhere else, choose Settings › Data › Edit Project Rules and change `roots`.

## Build it yourself

You need Xcode 26 or later.

```bash
Timeglade/build.sh --install
```

This replaces the copy in Applications and starts it.

[How time is counted, where the data is and every option](docs/DETAILS.md)

## Support

If Timeglade helps you, star this repository, [sponsor me on GitHub](https://github.com/sponsors/arizakevin) or [support my work on Ko-fi](https://ko-fi.com/kevinariza). Found a problem? [Open an issue](https://github.com/arizakevin/timeglade/issues).

## License

The code is under the [MIT License](LICENSE). The Timeglade name and icon are not included in it.

Made by [Kevin Ariza](https://www.kevinariza.info) at [Chelone Labs](https://www.chelonelabs.xyz).
