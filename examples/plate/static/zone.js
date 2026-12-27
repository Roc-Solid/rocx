// The browser's time zone, in the `zone` cookie: when the diary's day begins, until Goals says another
// (`Store.settle_zone!`). Android's half is android/PlateZone.kt.
document.cookie = `zone=${Intl.DateTimeFormat().resolvedOptions().timeZone}; Path=/; Max-Age=31536000; SameSite=Lax`;
