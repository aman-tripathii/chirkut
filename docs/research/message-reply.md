# Message reply in the island: research (2026-12-04)

The reference set's WhatsApp image shows a message banner in the notch with a reply field. This
note records what is possible on macOS and what needs checking before building it.

## What is verified

- There is no public API to read another app's notifications. `UNUserNotificationCenter` only
  lists the calling app's own notifications.
- The notification database (`~/Library/Group Containers/group.com.apple.usernoted`) is
  protected by macOS privacy controls and is a private format. Not an option.
- Banners are drawn by macOS's NotificationCenter process, and its windows are in the
  Accessibility tree. A Late Night Software forum thread shows a script reading banner text
  (an OTP from Mail or Messages) through System Events, which walks that same tree:
  https://forum.latenightsw.com/t/parsing-notifications-in-macos-sequoia/5001
- Chirkut already asks for Accessibility for the step D actions, so no new permission kind.

## What is not verified yet (needs a live check with Accessibility granted)

- The exact process and element path of a banner on macOS 26 (title, body, app, actions).
- Whether a banner's own "Reply" action can be pressed and typed into through Accessibility
  for WhatsApp, as it can for Messages. If not, the fallback is to open the conversation.
- Whether reading banners works when the banner style is "Alerts" vs "Banners", and when
  Focus hides banners (then there is nothing to read).

## Proposed design

1. An `AXObserver` on the NotificationCenter process for new windows; read the banner's app,
   title and body; ignore Chirkut's own.
2. Show it as an island banner (avatar or app icon, sender, message, "now") with a reply
   field, matching the reference.
3. Reply: press the banner's Reply action and type through Accessibility, after the user
   presses Send. Never send without the user's press; never read banners while the setting is
   off (default off, opt-in, since it reads message content).
4. Nothing leaves the Mac: the text is shown and typed locally, never sent to a model.

## Next step

A 30-minute spike once Accessibility is granted to Chirkut: dump the NotificationCenter tree
while a test notification shows (`osascript -e 'display notification "hi" with title "Test"'`),
then a Messages banner, then a WhatsApp one.
