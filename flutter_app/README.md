# Kyiv Region Light for Android

This is the Flutter Android app. Android notifications use Firebase Cloud Messaging and the Azure Function at `https://light-schedule-bzexa5bzb0ceath6.polandcentral-01.azurewebsites.net`.

## Firebase

The app is registered in Firebase project `light-kyiv` as `com.kyivregion.kyiv_light`. Android Firebase settings are in `android/app/google-services.json`; Firebase Core, Authentication, Firestore, and Cloud Messaging initialize at startup.

Email/password and Google sign-in are available from **Увійти для синхронізації обраних**. Signed-in users store their favorite outage groups in their private `users/{uid}` Firestore document. Favorites remain available locally and are used by the Azure notification subscription.

The default Firestore database is in `europe-central2` (Warsaw). The repository root contains `firebase.json`, `firestore.rules`, and `firestore.indexes.json`. After authenticating the Firebase CLI to the `light-kyiv` project, deploy the rules with `firebase deploy --only firestore:rules --project light-kyiv` from the repository root.

Enable Email/Password and Google under **Firebase Console → Authentication → Sign-in method**. Register the Android signing certificate SHA-1 for each build flavor in Firebase Project settings, then download a refreshed `google-services.json` if Firebase adds OAuth client entries. Keep any service-account key used by Azure out of Git and out of the app.
