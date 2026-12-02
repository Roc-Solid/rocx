import consent.Consent

## What the app asks about, once, for the plugin and the routes: analytics and marketing, kept on
## the reader's account too, for six months.
Privacy := [].{

	consent : Consent.Config
	consent = { purposes: [Analytics, Marketing], version: 1, keep: Account, max_age_days: 182 }
}
