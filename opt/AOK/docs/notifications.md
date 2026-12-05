# Notifications: `/dev/notification`

Write a JSON object to `/dev/notification` and iOS shows it as a notification,
like any other app's — a banner, a sound, an entry in Notification Center. It
is how a long build, a download or a cron job tells you it has finished while
you are in another app.

```sh
echo '{"title":"Build","body":"make finished"}' > /dev/notification
make && echo '{"title":"make","body":"done"}' > /dev/notification
echo '{"title":"Tea","body":"Ready","delay":180}' > /dev/notification   # in three minutes
```

JSON needs double quotes, so put the whole object in single quotes. To build
one from shell variables, `jq` does the quoting for you:

```sh
jq -nc --arg t "$host" --arg b "$msg" '{title:$t, body:$b}' > /dev/notification
```

## The fields

| field | type | what it does |
| --- | --- | --- |
| `title` | string, required | the notification's title |
| `body` | string, required | the text under it |
| `sound` | `true` | plays the default notification sound with it |
| `delay` | number of seconds | shows it that long from now instead of at once |
| `id` | string | a later write with the same `id` replaces it, so a progress message updates in place instead of piling up |
| `present` | array | how notifications show while AOK-Workstation is on screen: any of `"banner"`, `"sound"`, `"badge"`, `"list"` |

`present` is remembered: it applies to every notification after it, until the
app quits. Without one, a notification shows as a banner and in Notification
Center, with its sound if it has one, even while you are looking at the app.
A write that has only `present` sets it and posts nothing:

```sh
echo '{"present":["list"]}' > /dev/notification   # foreground: Notification Center only, no banner
```

## Permission

The first write that posts something asks iOS for permission. That write waits
up to five seconds for your answer and then fails with "connection timed out"
— but if you then allow notifications, its notification still appears. Every
write after that works at once.

On a Mac the request is a banner that disappears after a few seconds. If you
miss it, answer it from Notification Center, or turn on **Allow
notifications** in System Settings > Notifications > Workstation. On an iPhone
or iPad the setting is in Settings > Notifications > Workstation.

## The Notifications applet

**Notifications** (the Status group in Utilities, the Launcher, or
`ws-notifications`) is the Workspace's view of this device:

- **Permission** says whether iOS lets AOK-Workstation post, with **Open
  Settings** when it does not.
- **Mute** stops notifications from showing without breaking the scripts that
  send them: a write still succeeds and is listed, but nothing appears. It is
  kept across launches, and it leaves Notify When Done alone.
- **History** lists what has been sent since the app started, newest first:
  the title, the text, the program and its process ID, the time, and what
  became of it — Shown, Scheduled for a later time, Muted, Not allowed or
  Failed. **Clear** empties it. The list is kept in memory only and holds the
  last 200.

## Notify When Done

A Terminal window's ☰ menu has **Notify When Done**. Choose it while a command
is running and you get a notification when that command finishes; choose it
at the prompt and you get one when the next command you run finishes. The
notification is titled with the command's name and says which window it ran in
and how long it took. It is one notification: the watch ends with it, and until
then the menu offers **Cancel Notify When Done**.

It needs nothing in the guest and works with any shell, so it is the way to be
told about a command you have already started.

## Things worth knowing

- **A failed write says why.** The shell prints the error and `$?` is
  non-zero:
  - "invalid argument" (`EINVAL`): not one JSON object, a missing or empty
    `title` or `body`, a field of the wrong type, an unknown `present` value,
    a negative `delay`, or more than 8192 bytes;
  - "operation not permitted" (`EPERM`): notifications are not allowed;
  - "connection timed out" (`ETIMEDOUT`): iOS did not answer within five
    seconds — normally the first write, while the permission request is up.
- **Mute does not fail a write.** A muted write returns success, so a script
  cannot tell; the Notifications applet lists it as Muted.
- **A trailing newline is fine**, so `echo` works without `-n`. A write that is
  only a newline does nothing.
- **Reading it returns nothing** — end of file at once.
- **It exists only in the app.** The command-line build has no iOS to ask.

It is a device rather than a command for the same reason
[/dev/url](shortcuts.md#the-other-direction-devurl) is: it works from any root,
in a pipeline, a cron job or someone else's script, with nothing to install.
