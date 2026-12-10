# Native modules

Platform-specific code exposed to Dart through platform channels (ADR-0007). Logic stays in Dart; native code only does what Dart cannot.

Each module documents its channel here before it is merged.

| Channel | Platforms | Purpose | Status |
|---|---|---|---|
| `lartheca/secure_storage` | all | Tokens in the platform keychain | planned |
| `lartheca/biometrics` | iOS, Android, macOS | Unlock restricted libraries | planned |
| `lartheca/pip` | iOS, Android | Picture-in-Picture | planned |
| `lartheca/airplay` | iOS, macOS | AirPlay route picker | planned |
| `lartheca/downloads` | iOS, Android | Background downloads | planned |

## Template

```
### lartheca/<name>
Methods:
  - methodName(arg: Type) -> ReturnType
    Errors: CODE (when)
Events (EventChannel, if any):
  - ...
```
