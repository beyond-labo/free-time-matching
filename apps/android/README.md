# Android

Google Play internal track配布までの経路を検証する最小Jetpack Composeアプリです。
製品機能は招待リンクの受け取り（コードの表示とコピー）だけで、Backend API clientと認証はまだ実装していません。
namespace、Kotlin package、既定applicationIdは`com.beyondlabo.aimano`です。

JDK 21、Android SDK Platform 37、Build Tools 36.0.0を用意し、リポジトリルートから次を実行します。

```sh
bash scripts/android/test.sh
```

Gradle Wrapperは`apps/android/gradlew`にあり、AGP 9.4.0、Gradle 9.6.0、AGP内蔵Kotlin 2.2.10、Compose BOM 2026.08.00を固定しています。Gradleとcompiler toolchainはJDK 21で実行し、Android向けのJava/Kotlin bytecode targetは17に固定します。

upload key、Google Play Developer API、internal trackの初回設定は[Android CI/CD運用手順](../../docs/operations/android-ci-cd.md)を参照してください。
