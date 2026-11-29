# App Review Information Request — Draft

**Status:** Draft only. Replace the recording placeholder after capturing the submitted build on a physical iPhone running the latest iOS. Verify the app on that device before resubmitting.

## Notes for Review

Scoops Cash Flow is a manually maintained personal cash-flow ledger. It lets users enter an opening balance, paychecks and other income, and expenses (“scoops”), then calculates a running balance and summarizes the entries by pay period and category. The intended audience is people who want a simple way to tally income and spending they enter themselves. The app does not import or verify account transactions and does not provide financial advice.

To try the main flow, launch the app and enter an opening balance and currency. Tap Get started, start a pay period, and enter a paycheck as income. Tap Add a scoop, enter an expense, select a category, and save. The Overview shows the calculated balance and current-period totals. Use Periods to review pay periods and Scoops to review spending categories. In Settings, a reviewer can review the privacy information, export a JSON backup, record a dated balance adjustment, or enable the optional app lock.

There is no account registration, sign-in, or login; no credentials or sample files are needed. There is no user-generated content or subscription. One optional non-consumable in-app purchase, Unlimited Buckets, is available from version 1.2.

Core ledger functionality runs locally on the device. Purchases use Apple In-App Purchase. The app has no bank connection, third-party payment processor, external financial-data provider, analytics service, or developer-operated backend. It uses Apple’s LocalAuthentication API for optional device authentication, iOS Complete Data Protection for its local ledger file, and Apple’s system sharing interface when a user chooses to export a backup. The user chooses the destination for any exported file. The app includes links to its support and privacy pages.

The app’s functionality is consistent across regions. Users can choose from the supported currencies USD, CAD, GBP, EUR, AUD, NZD, and CHF; there are no region-specific features or financial providers.

Scoops is a personal financial record-keeping app, but it does not provide banking, investment, lending, payment, money-transfer, or financial-advice services. It is submitted by an individual developer, not a financial institution; there is no financial-institution partnership or licensing documentation. Please clarify whether Apple considers this manually operated, on-device ledger to fall under Guideline 3.2.1(viii), and whether any documentation or other requirements apply. The app contains no third-party financial content or data.

**Physical-device recording:** [Attach a recording of the submitted build, starting from a fresh launch and showing the main setup and ledger flow.]

## Recording checklist

- Use a physical iPhone running the latest iOS and the exact build under review.
- Start the screen recording before launching Scoops; show the app opening.
- Demonstrate opening-balance setup, starting a period, recording income, adding a scoop, and reviewing the resulting balance and period/category views.
- Optionally show Settings and the app lock if time allows. No login is needed.
- Do not record real personal financial data. Use fictional amounts and descriptions.
- Attach the video in the App Review message using **Reply to App Review → Attach File**. Do not claim it is attached until it has been uploaded.
- If the phone already contains personal ledger data, use a separate test device or safely clear only test data before recording.
