# Scoops Cash Flow

A local-first iPhone app for tracking paychecks and scoops (expenses), built with SwiftUI. The App Store name is Scoops and the in-app product name is Scoops Cash Flow. Open `MCF.xcodeproj` in Xcode and run the `MCF` target on an iOS 17 or newer simulator or device.

The ledger is stored as JSON in the app's Application Support directory. Amounts are stored in integer cents; the running balance, pay period totals, and category reports are derived from the ledger. Use Settings → Export ledger backup to create a JSON copy of the data, and Settings → Import ledger backup (or the same option on the first-run setup screen) to replace the ledger with a previously exported copy.

## Buckets

Buckets track money budgeted separately, such as a trip. Bucket scoops and outside deposits are stored inside the bucket, so they never affect available cash or pay periods. Money moved to or from available cash is recorded as a bucket transfer. Finishing a bucket adds one settlement transfer that is recalculated whenever the bucket changes.

One bucket is free. Creating more needs the one-time in-app purchase `com.mcf.scoops.unlimitedbuckets`; viewing, editing, exporting, importing, and deleting buckets is never locked. `Unlimited.storekit` provides the product when running from Xcode.

Run the unit tests with Product → Test in Xcode.

## Included

- Opening balance setup and currency selection
- Running available cash with carry-forward pay periods
- Paycheck and additional income entry
- Scoop (expense) entry, editing, deletion, search, and category filtering
- Custom categories and reassignment when deleting a category
- Active and historical period reporting
- Buckets for separately budgeted money, with optional unlimited buckets
- Category spending charts, with or without buckets, and local JSON export and import
- Optional Face ID, Touch ID, or device passcode app lock
- iPhone-only distribution target

No bank integrations are used. The ledger never leaves the device; the only network use is Apple’s StoreKit for the optional purchase.
