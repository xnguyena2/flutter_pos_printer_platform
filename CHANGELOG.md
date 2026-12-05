## 1.3.1

- iOS: the Bluetooth link state (`stateBluetooth` / `currentStatusBT`) is now always sent before
  `connect()` returns, also when the printer was already connected or could not be found. A caller
  that checks the status right after `await connect()` no longer sees a stale "connecting" state.

## 1.3.0

- iOS: Bluetooth LE transport rewritten in Swift on CoreBluetooth. The closed libGSDK library is removed.
  - No CoreBluetooth state restoration, so apps no longer need the `bluetooth-central` background mode
    (it was required before or the app crashed when scanning).
  - A saved printer reconnects after the app restarts, without scanning first.
  - Finds the write characteristic of common ESC/POS printers (ISSC 49535343, E7810A71, 18F0/2AF1,
    FFE0/FFE1, FF00/FF02, FFF0/FFF2), falling back to any writable characteristic.
  - Writes are chunked (150 bytes) and paced (5 ms, plus CoreBluetooth flow control). `send` now
    completes with the real result once every byte was sent. Tunable with
    `BluetoothPrinterConnector.iosChunkSize` / `iosChunkDelayMs`.
  - `connect` returns true once the printer can take data (it always returned false before), or false
    after 6 s when the printer is off or out of range (`BluetoothPrinterConnector.iosConnectTimeoutSeconds`).
- The `universal_ble` connector is removed, along with the `universal_ble` and `permission_handler`
  dependencies. `setForceUseOldBlueTooth` is kept for compatibility but no longer changes anything.

## 1.1.0

- Toast msgs english locale default

## 1.0.12

- Resolve minor bug [Android] 12

## 1.0.11

- Resolve minor bug dependecies

## 1.0.10

- Now android supports targetSdkVersion 31

## 1.0.9

- Resolve minor bug [Android] connection

## 1.0.8

- Resolve minor bug [Android] connection

## 1.0.6

- Resolve minor bug [Android] connection

## 1.0.6

- Resolve minor bug windows printer

## 1.0.5

- Get current status bt

## 1.0.4

- Solved Bug windows: USB

## 1.0.3

- Bug android notify events: Bluetooth

## 1.0.2

- Bug android connection interface: USB

## 1.0.1

- How to use it.

## 1.0.0

- Initial release.

## 1.1.2

- Fix ios wifi scan
- Fix windows print

## 1.1.3

- Fix dart version

## 1.1.4

- Fix android FLAG_MUTABLE to FLAG_IMMUTABLE

## 1.1.5

- Fix android target

## 1.1.6

- Fix android reciver postcast

## 1.1.7

- Fix android reciver postcast

## 1.1.8

- Fix android reciver postcast

## 1.2.0

- Bump to v1.2.0

## 1.2.1

- change back to image and add utils to folder
- fix raseter image

## 1.2.2

- fix capacity path file

## 1.2.3

- fix razter img

## 1.2.4

- fix razter img

## 1.2.5

- fix razter img

## 1.2.6

- fix razter img

## 1.2.7

- fix razter img

## 1.2.8

- fix android scan bluetooth recurise overflow permission

## 1.2.9

- fix android grandle

## 1.2.10

- fix android api 33

## 1.2.11

- fix check state blue

## 1.2.12

- change fill color to white insteal black

## 1.2.13

- change tousing universal in IOS

## 1.2.14

- change back to use old bluetooth

## 1.2.15

- fix android stack overflow

## 1.2.16

- fix print label encode

## 1.2.17

- fix resize correct width

## 1.2.18

- fix smooth bluetooth

## 1.2.19

- fix smooth bluetooth

## 1.2.20

- fix smooth bluetooth

## 1.2.21

- fix smooth bluetooth

## 1.2.22

- fix smooth bluetooth

## 1.2.23

- fix smooth bluetooth

## 1.2.24

- fix smooth bluetooth

## 1.2.25

- outdate lib

## 1.2.26

- Updates minimum supported SDK version to Flutter 3.44/Dart 3.12.
- Migrates to built-in Kotlin

## 1.2.27

- Updates lib dependenci

## 1.2.28

- Updates lib dependenci

## 1.2.29

- spm

## 1.2.30

- print label

## 1.2.31

- print label

## 1.2.32

- upgrade flutter
