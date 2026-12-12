# Blind Book Swipe

An iPhone app for going through the audiobook list one book at a time, made to work well with VoiceOver.
It is a companion to the audiobook helper web page (port 8770) and uses the same usernames and passwords.

- Each screen shows one book: its title, author, series and synopsis (cut off at the bottom of the screen;
  VoiceOver reads all of it), and how many books are left.
- **Swipe up to keep, swipe down to delete**, anywhere on the screen. With VoiceOver on, the whole screen is one item:
  swipe up or down with one finger (the same gesture as adjusting a slider). Without VoiceOver, drag the screen up or
  down. Keep, Delete and Undo are also in VoiceOver's Actions rotor.
- A book in a series: the swipe is for **the whole series** (every book of it on the list).
- **Undo** (top left) takes back the last keep or delete, one at a time.
- Books go A to Z by title. The server remembers the last book swiped for each person, so the app carries on from
  there, and the web page's **Last book** link opens that book.
- Delete does the same as on the web page: books still on the PC are moved to the `_Deleted` folder (they can be
  brought back until it is emptied), and books already on Audiobookshelf are put on the list to delete there.
- Kept books don't come back in the app. The web page's list stays the same.

## Building

GitHub builds the app on its Macs; no Mac is needed.

- **Build check** runs on every push and only checks that the app builds.
- **TestFlight** runs on every push to `main` (or with "Run workflow") and sends the app to TestFlight. It needs four
  repository secrets: `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (the text of the App Store Connect API key's .p8
  file) and `APPLE_TEAM_ID`. The app must exist in App Store Connect with the name **Blind Book Swipe** and the
  Bundle ID `com.home.blindbookswipe`. The first run registers the Bundle ID if it is missing.
