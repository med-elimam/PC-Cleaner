# Contributing

Thanks for helping. Bug reports, translations, new cleaning rules and pull requests are all welcome.

## Build and test

You need Windows 10 or 11. Nothing else to install.

```powershell
powershell -ExecutionPolicy Bypass -File build.ps1
powershell -ExecutionPolicy Bypass -File tests\Test-Engine.ps1
```

The program is written to `dist\PC-Cleaner-Setup.exe`. The tests only check what would be selected. They delete nothing.

## Add a language

1. Copy `src/lang/en.json` to `src/lang/<code>.json`, for example `fr.json`.
2. Translate the text on the right. Keep the names on the left and the `{0}` placeholders.
3. For right-to-left languages set `lang.flow` to `RightToLeft` and `lang.align` to `Right`.
4. Run the build. The language appears in the menu by itself.

## Add a cleaning rule

1. Add a line to `$script:Rules` in `src/Engine.ps1`.
2. Add a case to `Get-RulePaths` that returns what may be deleted, and one to `Test-RulePresent` if the software is optional.
3. Add `rule.<id>` and `rule.<id>.desc` to every file in `src/lang`.
4. Add a check to `tests/Test-Engine.ps1`.

A rule may be on by default only if everything it deletes is created again automatically.

## Files

| Path | What it holds |
| :--- | :--- |
| `src/App.ps1` | The window's behaviour |
| `src/MainWindow.xaml` | The window's layout and style |
| `src/Engine.ps1` | Scanning and cleaning |
| `src/Scan.cs`, `src/Mft.cs` | Fast folder and disk reading |
| `src/Launcher.cs` | Install, uninstall and start |
| `src/lang/` | Text in each language |
