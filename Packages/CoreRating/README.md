# CoreRating

Asks for an App Store rating at a good moment, and not too often. Depends on nothing but the system frameworks.

```swift
let rating = AskForRatingUseCase(
    store: UserDefaultsRatingHistoryStore(), prompt: AppStoreRatingPrompt(), version: "1.0"
)
```

Tell it about each success. `RatingPolicy` decides, from how many there were, when it last asked and in which version.
