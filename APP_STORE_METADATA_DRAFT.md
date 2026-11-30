# Scoops App Store Metadata — Draft

Use this as a starting point in App Store Connect. Confirm the app name is available, verify every claim against the release build, and adjust the copy before submitting.

## Product page

**Name:** Scoops  
**Subtitle:** Paychecks, scoops & cash flow  
**Promotional text:** Make every paycheck go a little further. Track available cash, record each scoop, and see what carries forward.

**Description:**

Scoops Cash Flow is a manual ledger for keeping a running tally of the income and expenses you enter. Start with an opening balance, record paychecks and other income, and log each expense as a scoop.

See the balance calculated from your entries, review totals for a pay period, and look back at past periods and spending by category. Pay periods start when you choose; Scoops does not connect to a bank or automatically import or verify transactions.

With Scoops, you can:

- Set an opening balance and choose a currency
- Record paychecks and other income
- Add, edit, categorize, backdate, or delete expense entries (“scoops”)
- Record a dated balance adjustment
- View the running balance and pay-period totals based on your entries
- Review past pay periods and spending by category
- Track separately budgeted money, such as a trip, in a bucket that stays out of your paycheck totals
- Save toward a goal over time, from available cash or elsewhere, then spend from the same bucket
- See category spending with or without buckets
- Export a JSON ledger backup and import it again later
- Optionally lock the app with Face ID, Touch ID, or your device passcode

Your ledger is stored on your device. Scoops does not connect to financial accounts or send your ledger to the developer or a third-party server. If you export a backup, you choose where it is saved or shared.

One bucket is included for free. Scoops Plus, an optional one-time purchase, unlocks unlimited buckets.

Scoops is a manual record-keeping and arithmetic tool. It does not provide financial, tax, investment, or legal advice, or recommend financial decisions.

**Keywords:** expense,spending,ledger,balance,payday,income,manual,accounting,transactions,calculator,pay period

## App Review notes draft

Scoops is an offline, manually entered cash-flow ledger. It has no account sign-in, bank connection, money-transfer feature, lending, investing, or financial advice. “Bucket transfers” are bookkeeping entries only; no real money moves. The only purchase is one optional non-consumable, Scoops Plus (`com.mcf.scoops.plus`), sold through Apple In-App Purchase. No demo credentials are required.

To review the main flow:

1. On first launch, enter an opening cash balance and tap **Get started**.
2. On Overview, start a pay period and enter a paycheck.
3. Tap **Add a scoop**, choose a category, and save an amount.
4. Open **Periods** to review the period, or **Scoops** to review category spending.
5. In **Settings**, review the privacy information, export or import a backup, or enable the optional app lock.
6. On Overview, tap **Buckets**, create a bucket, and add a scoop to it. Turn on **Save toward a goal** to fill a bucket over time. The first bucket is free.
7. Return to **Buckets** and tap **+** again to see the Scoops Plus purchase. **Restore Purchases** is there and in **Settings**.

The app lock uses Apple LocalAuthentication. If testing in Simulator, Face ID/passcode behavior may depend on the simulator’s authentication setup. The core ledger flow does not require app lock.

## What’s New in 1.2

- Buckets: track money you’ve budgeted separately, like a trip, without counting it against your paycheck.
- Save toward a goal: fill a bucket over time, then spend from it.
- See category spending for everyday scoops, buckets, or both.
- Your first bucket is free. Scoops Plus unlocks unlimited buckets with a one-time purchase.

## In-app purchase

- Type: Non-Consumable
- Reference name: Scoops Plus
- Product ID: `com.mcf.scoops.plus`
- Price: $1.99 (USD)
- Family Sharing: Off
- Display name: Scoops Plus
- Description: Create as many buckets as you like.
- Review screenshot: the Scoops Plus screen

## Details still needed in App Store Connect

- Privacy-policy URL: https://main--scoops--jamesmcconnell-code.aem.live/#privacy-policy
- Support URL: https://main--scoops--jamesmcconnell-code.aem.live/#support
- Seller/contact details from the active developer account
- App Store screenshots captured from the release build
- App category, age-rating answers, privacy declarations, and export-compliance answers
- App availability and Free price setting
- App Review classification response for Guideline 3.2.1(viii)
