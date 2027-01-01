# Screenshot App with Selective Blur — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a Windows WPF screenshot tool (spec: `docs/superpowers/specs/2026-07-11-screenshot-blur-app-design.md`) with region selection, a selective Gaussian blur tool, and Copy-to-clipboard / Save actions with a configurable default save folder.

**Architecture:** A tray-only WPF app (no visible main window at startup). A global hotkey (Ctrl+Shift+S) or tray "New Capture" opens a full-virtual-desktop overlay window showing a frozen, dimmed screenshot. Dragging reveals a crisp selection; on release a floating toolbar offers Blur / Copy / Save / Cancel. Blur boxes are composited into the final bitmap at export time.

**Tech Stack:** C# / .NET 8, WPF, `System.Drawing.Common` (GDI capture + bitmap manipulation), `Hardcodet.NotifyIcon.Wpf` (tray icon), Win32 `RegisterHotKey` via P/Invoke, xUnit for tests.

## Global Constraints

- Platform: Windows only. No cross-platform support.
- Distribution: published as a self-contained single `.exe` (`win-x64`).
- Tray icon: `Hardcodet.NotifyIcon.Wpf`. Tray menu: **New Capture**, **Settings**, **Exit**.
- Screen capture: `System.Drawing.Graphics.CopyFromScreen`, covering the full virtual desktop (all monitors), computed from `SystemParameters.VirtualScreen*`.
- Global hotkey: Win32 `RegisterHotKey` via P/Invoke. Fixed combo `Ctrl+Shift+S`. Not user-configurable.
- Default save folder: `Documents\screen`. User-configurable via Settings window. Persisted as JSON at `%AppData%\ScreenBlur\settings.json`.
- Save also copies the saved file's path to the clipboard as text by default (`AppSettings.CopyPathOnSave`, default `true`), toggleable off via a checkbox in the Settings window. This is independent of the Copy button's image-to-clipboard behavior.
- Screenshot filename format: `screenshot_yyyy-MM-dd_HHmmss.png`.
- Blur: adjustable-radius Gaussian/box blur, pure C# (no native/native-interop blur dependency beyond `System.Drawing.Common`).
- Copy and Save both close the overlay immediately on success. Cancel/`Esc` discards with no clipboard/disk write.
- Save creates the target folder if missing; save/clipboard failures show an error and leave the overlay open for retry.

## Implementation note (deviation from spec, flagged for visibility)

The spec's blur-box description says a hover state on a placed box shows a strength control, a **drag handle to reposition/resize**, and a remove ✕. Full drag-to-resize/reposition after placement is a meaningfully bigger chunk of WPF hit-testing/adorner work for limited benefit, since removing and redrawing a box is just as fast. This plan implements: **scroll-wheel-while-hovering to adjust radius**, and **right-click to remove**, but does **not** implement post-placement resize/reposition — if you want a box in a different place, remove it and redraw. Flag this to the user before/while implementing in case they want full resize support; it can be added as a follow-up task.

---

### Task 1: Project scaffolding

**Files:**
- Create: `ScreenBlur.sln`
- Create: `src/ScreenBlur/ScreenBlur.csproj`
- Create: `src/ScreenBlur/App.xaml`, `src/ScreenBlur/App.xaml.cs` (template defaults, replaced in Task 8)
- Create: `tests/ScreenBlur.Tests/ScreenBlur.Tests.csproj`
- Create: `.gitignore`

**Interfaces:**
- Produces: a buildable solution with `src/ScreenBlur` (WPF exe, `net8.0-windows`) and `tests/ScreenBlur.Tests` (xUnit, `net8.0-windows`, references `ScreenBlur.csproj`). Both projects have `System.Drawing.Common` installed. `ScreenBlur.csproj` also has `Hardcodet.NotifyIcon.Wpf`.

- [ ] **Step 1: Create the solution and projects**

Run from the repo root (`C:\Users\psilv\OneDrive\Documents\GitHub\screen`):

```bash
dotnet new sln -n ScreenBlur
dotnet new wpf -n ScreenBlur -o src/ScreenBlur -f net8.0-windows
dotnet new xunit -n ScreenBlur.Tests -o tests/ScreenBlur.Tests -f net8.0-windows
dotnet sln add src/ScreenBlur/ScreenBlur.csproj tests/ScreenBlur.Tests/ScreenBlur.Tests.csproj
dotnet add tests/ScreenBlur.Tests/ScreenBlur.Tests.csproj reference src/ScreenBlur/ScreenBlur.csproj
```

- [ ] **Step 2: Add package references**

```bash
dotnet add src/ScreenBlur/ScreenBlur.csproj package System.Drawing.Common
dotnet add src/ScreenBlur/ScreenBlur.csproj package Hardcodet.NotifyIcon.Wpf
dotnet add tests/ScreenBlur.Tests/ScreenBlur.Tests.csproj package System.Drawing.Common
```

- [ ] **Step 3: Add a `.gitignore`**

Create `.gitignore` at the repo root:

```
bin/
obj/
*.user
```

- [ ] **Step 4: Verify the solution builds**

Run: `dotnet build ScreenBlur.sln`
Expected: `Build succeeded.` with 0 errors (the default xUnit template test and default WPF template both compile as-is).

- [ ] **Step 5: Verify the default test runs**

Run: `dotnet test tests/ScreenBlur.Tests/ScreenBlur.Tests.csproj`
Expected: 1 test passes (the template's placeholder test).

- [ ] **Step 6: Commit**

```bash
git add ScreenBlur.sln src/ScreenBlur tests/ScreenBlur.Tests .gitignore
git commit -m "chore: scaffold ScreenBlur solution (WPF app + xUnit tests)"
```

---

### Task 2: AppSettings model + SettingsService

**Files:**
- Create: `src/ScreenBlur/Models/AppSettings.cs`
- Create: `src/ScreenBlur/Services/SettingsService.cs`
- Test: `tests/ScreenBlur.Tests/SettingsServiceTests.cs`

**Interfaces:**
- Produces:
  - `ScreenBlur.Models.AppSettings { string SaveFolder }`, `AppSettings.GetDefaultSaveFolder() -> string`
  - `ScreenBlur.Services.SettingsService(string configPath)`, `.LoadOrCreateDefault() -> AppSettings`, `.Save(AppSettings settings) -> void`, static `SettingsService.GetDefaultConfigPath() -> string`

- [ ] **Step 1: Write the failing tests**

Create `tests/ScreenBlur.Tests/SettingsServiceTests.cs`:

```csharp
using System;
using System.IO;
using ScreenBlur.Models;
using ScreenBlur.Services;
using Xunit;

namespace ScreenBlur.Tests;

public class SettingsServiceTests : IDisposable
{
    private readonly string _tempDir;
    private readonly string _configPath;

    public SettingsServiceTests()
    {
        _tempDir = Path.Combine(Path.GetTempPath(), "ScreenBlurTests_" + Guid.NewGuid());
        Directory.CreateDirectory(_tempDir);
        _configPath = Path.Combine(_tempDir, "settings.json");
    }

    [Fact]
    public void LoadOrCreateDefault_WhenFileMissing_CreatesFileWithDefaultSaveFolder()
    {
        var service = new SettingsService(_configPath);

        var settings = service.LoadOrCreateDefault();

        Assert.Equal(AppSettings.GetDefaultSaveFolder(), settings.SaveFolder);
        Assert.True(File.Exists(_configPath));
    }

    [Fact]
    public void Save_ThenLoad_RoundTripsCustomSaveFolder()
    {
        var service = new SettingsService(_configPath);
        var settings = new AppSettings { SaveFolder = @"D:\CustomShots" };

        service.Save(settings);
        var reloaded = service.LoadOrCreateDefault();

        Assert.Equal(@"D:\CustomShots", reloaded.SaveFolder);
    }

    [Fact]
    public void Save_CreatesConfigDirectory_WhenMissing()
    {
        var nestedPath = Path.Combine(_tempDir, "nested", "settings.json");
        var service = new SettingsService(nestedPath);

        service.Save(new AppSettings { SaveFolder = @"C:\Shots" });

        Assert.True(File.Exists(nestedPath));
    }

    public void Dispose()
    {
        if (Directory.Exists(_tempDir))
        {
            Directory.Delete(_tempDir, recursive: true);
        }
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `dotnet test tests/ScreenBlur.Tests/ScreenBlur.Tests.csproj --filter SettingsServiceTests`
Expected: build errors — `AppSettings` and `SettingsService` do not exist yet.

- [ ] **Step 3: Implement `AppSettings`**

Create `src/ScreenBlur/Models/AppSettings.cs`:

```csharp
using System;
using System.IO;

namespace ScreenBlur.Models;

public class AppSettings
{
    public string SaveFolder { get; set; } = GetDefaultSaveFolder();

    public static string GetDefaultSaveFolder()
    {
        var documents = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
        return Path.Combine(documents, "screen");
    }
}
```

- [ ] **Step 4: Implement `SettingsService`**

Create `src/ScreenBlur/Services/SettingsService.cs`:

```csharp
using System;
using System.IO;
using System.Text.Json;
using ScreenBlur.Models;

namespace ScreenBlur.Services;

public class SettingsService
{
    private readonly string _configPath;

    public SettingsService(string configPath)
    {
        _configPath = configPath;
    }

    public static string GetDefaultConfigPath()
    {
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        return Path.Combine(appData, "ScreenBlur", "settings.json");
    }

    public AppSettings LoadOrCreateDefault()
    {
        if (!File.Exists(_configPath))
        {
            var defaults = new AppSettings();
            Save(defaults);
            return defaults;
        }

        var json = File.ReadAllText(_configPath);
        var settings = JsonSerializer.Deserialize<AppSettings>(json);
        return settings ?? new AppSettings();
    }

    public void Save(AppSettings settings)
    {
        var directory = Path.GetDirectoryName(_configPath);
        if (!string.IsNullOrEmpty(directory) && !Directory.Exists(directory))
        {
            Directory.CreateDirectory(directory);
        }

        var json = JsonSerializer.Serialize(settings, new JsonSerializerOptions { WriteIndented = true });
        File.WriteAllText(_configPath, json);
    }
}
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `dotnet test tests/ScreenBlur.Tests/ScreenBlur.Tests.csproj --filter SettingsServiceTests`
Expected: 3 tests pass.

- [ ] **Step 6: Commit**

```bash
git add src/ScreenBlur/Models/AppSettings.cs src/ScreenBlur/Services/SettingsService.cs tests/ScreenBlur.Tests/SettingsServiceTests.cs
git commit -m "feat: add AppSettings model and JSON-backed SettingsService"
```

---

### Task 3: Screenshot filename generator

**Files:**
- Create: `src/ScreenBlur/Services/ScreenshotFileNameGenerator.cs`
- Test: `tests/ScreenBlur.Tests/ScreenshotFileNameGeneratorTests.cs`

**Interfaces:**
- Produces: `ScreenBlur.Services.ScreenshotFileNameGenerator.Generate(DateTime timestamp) -> string`

- [ ] **Step 1: Write the failing test**

Create `tests/ScreenBlur.Tests/ScreenshotFileNameGeneratorTests.cs`:

```csharp
using System;
using ScreenBlur.Services;
using Xunit;

namespace ScreenBlur.Tests;

public class ScreenshotFileNameGeneratorTests
{
    [Fact]
    public void Generate_FormatsTimestampAsExpectedFileName()
    {
        var timestamp = new DateTime(2026, 7, 11, 14, 30, 22);

        var fileName = ScreenshotFileNameGenerator.Generate(timestamp);

        Assert.Equal("screenshot_2026-07-11_143022.png", fileName);
    }

    [Fact]
    public void Generate_PadsSingleDigitComponents()
    {
        var timestamp = new DateTime(2026, 1, 2, 3, 4, 5);

        var fileName = ScreenshotFileNameGenerator.Generate(timestamp);

        Assert.Equal("screenshot_2026-01-02_030405.png", fileName);
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `dotnet test tests/ScreenBlur.Tests/ScreenBlur.Tests.csproj --filter ScreenshotFileNameGeneratorTests`
Expected: build error — `ScreenshotFileNameGenerator` does not exist yet.

- [ ] **Step 3: Implement the generator**

Create `src/ScreenBlur/Services/ScreenshotFileNameGenerator.cs`:

```csharp
using System;

namespace ScreenBlur.Services;

public static class ScreenshotFileNameGenerator
{
    public static string Generate(DateTime timestamp)
    {
        return $"screenshot_{timestamp:yyyy-MM-dd_HHmmss}.png";
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `dotnet test tests/ScreenBlur.Tests/ScreenBlur.Tests.csproj --filter ScreenshotFileNameGeneratorTests`
Expected: 2 tests pass.

- [ ] **Step 5: Commit**

```bash
git add src/ScreenBlur/Services/ScreenshotFileNameGenerator.cs tests/ScreenBlur.Tests/ScreenshotFileNameGeneratorTests.cs
git commit -m "feat: add screenshot filename generator"
```

---

### Task 4: BlurService (box-blur approximation of Gaussian blur)

**Files:**
- Create: `src/ScreenBlur/Services/BlurService.cs`
- Test: `tests/ScreenBlur.Tests/BlurServiceTests.cs`

**Interfaces:**
- Produces: `ScreenBlur.Services.BlurService.ApplyBlur(System.Drawing.Bitmap source, System.Drawing.Rectangle region, int radius) -> System.Drawing.Bitmap`. Returns a **new** bitmap, same dimensions as `source`; pixels outside `region` are unchanged, pixels inside `region` are blurred. Caller owns (must dispose) both `source` and the returned bitmap.

- [ ] **Step 1: Write the failing tests**

Create `tests/ScreenBlur.Tests/BlurServiceTests.cs`:

```csharp
using System.Drawing;
using ScreenBlur.Services;
using Xunit;

namespace ScreenBlur.Tests;

public class BlurServiceTests
{
    private static Bitmap CreateCheckerboard(int size)
    {
        var bitmap = new Bitmap(size, size);
        for (var y = 0; y < size; y++)
        {
            for (var x = 0; x < size; x++)
            {
                var isBlack = (x + y) % 2 == 0;
                bitmap.SetPixel(x, y, isBlack ? Color.Black : Color.White);
            }
        }
        return bitmap;
    }

    [Fact]
    public void ApplyBlur_LeavesPixelsOutsideRegionUnchanged()
    {
        using var source = CreateCheckerboard(8);
        var region = new Rectangle(4, 4, 4, 4);

        using var result = BlurService.ApplyBlur(source, region, radius: 2);

        for (var y = 0; y < 4; y++)
        {
            for (var x = 0; x < 4; x++)
            {
                Assert.Equal(source.GetPixel(x, y), result.GetPixel(x, y));
            }
        }
    }

    [Fact]
    public void ApplyBlur_ChangesPixelsInsideRegion()
    {
        using var source = CreateCheckerboard(8);
        var region = new Rectangle(2, 2, 4, 4);

        using var result = BlurService.ApplyBlur(source, region, radius: 2);

        var changedAny = false;
        for (var y = 2; y < 6; y++)
        {
            for (var x = 2; x < 6; x++)
            {
                if (source.GetPixel(x, y) != result.GetPixel(x, y))
                {
                    changedAny = true;
                }
            }
        }

        Assert.True(changedAny);
    }

    [Fact]
    public void ApplyBlur_ReturnsSameDimensionsAsSource()
    {
        using var source = CreateCheckerboard(10);

        using var result = BlurService.ApplyBlur(source, new Rectangle(0, 0, 5, 5), radius: 1);

        Assert.Equal(source.Width, result.Width);
        Assert.Equal(source.Height, result.Height);
    }

    [Fact]
    public void ApplyBlur_WithZeroRadius_ReturnsUnchangedCopy()
    {
        using var source = CreateCheckerboard(4);

        using var result = BlurService.ApplyBlur(source, new Rectangle(0, 0, 4, 4), radius: 0);

        for (var y = 0; y < 4; y++)
        {
            for (var x = 0; x < 4; x++)
            {
                Assert.Equal(source.GetPixel(x, y), result.GetPixel(x, y));
            }
        }
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `dotnet test tests/ScreenBlur.Tests/ScreenBlur.Tests.csproj --filter BlurServiceTests`
Expected: build error — `BlurService` does not exist yet.

- [ ] **Step 3: Implement `BlurService`**

Create `src/ScreenBlur/Services/BlurService.cs`:

```csharp
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace ScreenBlur.Services;

public static class BlurService
{
    public static Bitmap ApplyBlur(Bitmap source, Rectangle region, int radius)
    {
        var result = new Bitmap(source);

        if (radius < 1)
        {
            return result;
        }

        var bounds = new Rectangle(0, 0, source.Width, source.Height);
        var clampedRegion = Rectangle.Intersect(region, bounds);

        if (clampedRegion.Width <= 0 || clampedRegion.Height <= 0)
        {
            return result;
        }

        using var crop = source.Clone(clampedRegion, source.PixelFormat);
        using var blurred = BoxBlur(crop, radius);

        using (var g = Graphics.FromImage(result))
        {
            g.DrawImage(blurred, clampedRegion.Location);
        }

        return result;
    }

    private static Bitmap BoxBlur(Bitmap source, int radius)
    {
        var width = source.Width;
        var height = source.Height;

        var srcData = source.LockBits(new Rectangle(0, 0, width, height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        var pixels = new byte[srcData.Stride * height];
        Marshal.Copy(srcData.Scan0, pixels, 0, pixels.Length);
        source.UnlockBits(srcData);

        var stride = srcData.Stride;
        var horizontal = BoxBlurPass(pixels, width, height, stride, radius, horizontal: true);
        var both = BoxBlurPass(horizontal, width, height, stride, radius, horizontal: false);

        var result = new Bitmap(width, height, PixelFormat.Format32bppArgb);
        var dstData = result.LockBits(new Rectangle(0, 0, width, height), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
        Marshal.Copy(both, 0, dstData.Scan0, both.Length);
        result.UnlockBits(dstData);

        return result;
    }

    private static byte[] BoxBlurPass(byte[] pixels, int width, int height, int stride, int radius, bool horizontal)
    {
        var output = new byte[pixels.Length];

        for (var y = 0; y < height; y++)
        {
            for (var x = 0; x < width; x++)
            {
                long a = 0, r = 0, g = 0, b = 0;
                var count = 0;

                for (var offset = -radius; offset <= radius; offset++)
                {
                    var sx = horizontal ? x + offset : x;
                    var sy = horizontal ? y : y + offset;

                    if (sx < 0 || sx >= width || sy < 0 || sy >= height)
                    {
                        continue;
                    }

                    var i = sy * stride + sx * 4;
                    b += pixels[i];
                    g += pixels[i + 1];
                    r += pixels[i + 2];
                    a += pixels[i + 3];
                    count++;
                }

                var oi = y * stride + x * 4;
                output[oi] = (byte)(b / count);
                output[oi + 1] = (byte)(g / count);
                output[oi + 2] = (byte)(r / count);
                output[oi + 3] = (byte)(a / count);
            }
        }

        return output;
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `dotnet test tests/ScreenBlur.Tests/ScreenBlur.Tests.csproj --filter BlurServiceTests`
Expected: 4 tests pass.

- [ ] **Step 5: Commit**

```bash
git add src/ScreenBlur/Services/BlurService.cs tests/ScreenBlur.Tests/BlurServiceTests.cs
git commit -m "feat: add BlurService with box-blur approximation of Gaussian blur"
```

---

### Task 5: BlurBox model + CaptureComposer

**Files:**
- Create: `src/ScreenBlur/Models/BlurBox.cs`
- Create: `src/ScreenBlur/Services/CaptureComposer.cs`
- Test: `tests/ScreenBlur.Tests/CaptureComposerTests.cs`

**Interfaces:**
- Consumes: `BlurService.ApplyBlur(Bitmap, Rectangle, int) -> Bitmap` (Task 4).
- Produces:
  - `ScreenBlur.Models.BlurBox { int X, Y, Width, Height, Radius = 12 }`, `.ToRectangle() -> System.Drawing.Rectangle`
  - `ScreenBlur.Services.CaptureComposer.Compose(Bitmap captureRegion, IEnumerable<BlurBox> blurBoxes) -> Bitmap`. Returns a new bitmap with every blur box applied; caller owns the result. Does not dispose `captureRegion`.

- [ ] **Step 1: Write the failing tests**

Create `tests/ScreenBlur.Tests/CaptureComposerTests.cs`:

```csharp
using System.Collections.Generic;
using System.Drawing;
using ScreenBlur.Models;
using ScreenBlur.Services;
using Xunit;

namespace ScreenBlur.Tests;

public class CaptureComposerTests
{
    private static Bitmap CreateCheckerboard(int size)
    {
        var bitmap = new Bitmap(size, size);
        for (var y = 0; y < size; y++)
        {
            for (var x = 0; x < size; x++)
            {
                var isBlack = (x + y) % 2 == 0;
                bitmap.SetPixel(x, y, isBlack ? Color.Black : Color.White);
            }
        }
        return bitmap;
    }

    [Fact]
    public void Compose_WithNoBlurBoxes_ReturnsPixelIdenticalCopy()
    {
        using var source = CreateCheckerboard(6);

        using var result = CaptureComposer.Compose(source, new List<BlurBox>());

        for (var y = 0; y < 6; y++)
        {
            for (var x = 0; x < 6; x++)
            {
                Assert.Equal(source.GetPixel(x, y), result.GetPixel(x, y));
            }
        }
    }

    [Fact]
    public void Compose_WithOneBlurBox_ChangesOnlyThatRegion()
    {
        using var source = CreateCheckerboard(8);
        var boxes = new List<BlurBox>
        {
            new() { X = 2, Y = 2, Width = 4, Height = 4, Radius = 2 }
        };

        using var result = CaptureComposer.Compose(source, boxes);

        Assert.Equal(source.GetPixel(0, 0), result.GetPixel(0, 0));

        var changedAny = false;
        for (var y = 2; y < 6; y++)
        {
            for (var x = 2; x < 6; x++)
            {
                if (source.GetPixel(x, y) != result.GetPixel(x, y))
                {
                    changedAny = true;
                }
            }
        }
        Assert.True(changedAny);
    }

    [Fact]
    public void Compose_WithMultipleBlurBoxes_AppliesAllOfThem()
    {
        using var source = CreateCheckerboard(10);
        var boxes = new List<BlurBox>
        {
            new() { X = 0, Y = 0, Width = 3, Height = 3, Radius = 2 },
            new() { X = 6, Y = 6, Width = 3, Height = 3, Radius = 2 }
        };

        using var result = CaptureComposer.Compose(source, boxes);

        var firstBoxChanged = false;
        for (var y = 0; y < 3; y++)
        for (var x = 0; x < 3; x++)
            if (source.GetPixel(x, y) != result.GetPixel(x, y)) firstBoxChanged = true;

        var secondBoxChanged = false;
        for (var y = 6; y < 9; y++)
        for (var x = 6; x < 9; x++)
            if (source.GetPixel(x, y) != result.GetPixel(x, y)) secondBoxChanged = true;

        Assert.True(firstBoxChanged);
        Assert.True(secondBoxChanged);
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `dotnet test tests/ScreenBlur.Tests/ScreenBlur.Tests.csproj --filter CaptureComposerTests`
Expected: build error — `BlurBox` and `CaptureComposer` do not exist yet.

- [ ] **Step 3: Implement `BlurBox`**

Create `src/ScreenBlur/Models/BlurBox.cs`:

```csharp
using System.Drawing;

namespace ScreenBlur.Models;

public class BlurBox
{
    public int X { get; set; }
    public int Y { get; set; }
    public int Width { get; set; }
    public int Height { get; set; }
    public int Radius { get; set; } = 12;

    public Rectangle ToRectangle() => new(X, Y, Width, Height);
}
```

- [ ] **Step 4: Implement `CaptureComposer`**

Create `src/ScreenBlur/Services/CaptureComposer.cs`:

```csharp
using System.Collections.Generic;
using System.Drawing;
using ScreenBlur.Models;

namespace ScreenBlur.Services;

public static class CaptureComposer
{
    public static Bitmap Compose(Bitmap captureRegion, IEnumerable<BlurBox> blurBoxes)
    {
        var current = new Bitmap(captureRegion);

        foreach (var box in blurBoxes)
        {
            var next = BlurService.ApplyBlur(current, box.ToRectangle(), box.Radius);
            current.Dispose();
            current = next;
        }

        return current;
    }
}
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `dotnet test tests/ScreenBlur.Tests/ScreenBlur.Tests.csproj --filter CaptureComposerTests`
Expected: 3 tests pass.

- [ ] **Step 6: Commit**

```bash
git add src/ScreenBlur/Models/BlurBox.cs src/ScreenBlur/Services/CaptureComposer.cs tests/ScreenBlur.Tests/CaptureComposerTests.cs
git commit -m "feat: add BlurBox model and CaptureComposer for compositing blur boxes"
```

---

### Task 6: ScreenCaptureService + BitmapUtil

**Files:**
- Create: `src/ScreenBlur/Services/ScreenCaptureService.cs`
- Create: `src/ScreenBlur/Services/BitmapUtil.cs`
- Test: `tests/ScreenBlur.Tests/ScreenCaptureServiceTests.cs`

**Interfaces:**
- Produces:
  - `ScreenBlur.Services.ScreenCaptureService.CaptureVirtualDesktop(out System.Drawing.Rectangle bounds) -> System.Drawing.Bitmap`
  - `ScreenBlur.Services.BitmapUtil.ToBitmapSource(System.Drawing.Bitmap bitmap) -> System.Windows.Media.Imaging.BitmapSource`
  - `ScreenBlur.Services.BitmapUtil.Crop(System.Drawing.Bitmap source, System.Drawing.Rectangle region) -> System.Drawing.Bitmap`

This task requires a live Windows desktop session (real screen to capture), so its test only checks dimensions/non-null output; the visual correctness is checked manually.

- [ ] **Step 1: Write the test**

Create `tests/ScreenBlur.Tests/ScreenCaptureServiceTests.cs`:

```csharp
using System.Windows;
using ScreenBlur.Services;
using Xunit;

namespace ScreenBlur.Tests;

public class ScreenCaptureServiceTests
{
    [Fact]
    public void CaptureVirtualDesktop_ReturnsBitmapMatchingVirtualScreenDimensions()
    {
        var service = new ScreenCaptureService();

        using var bitmap = service.CaptureVirtualDesktop(out var bounds);

        Assert.Equal((int)SystemParameters.VirtualScreenWidth, bounds.Width);
        Assert.Equal((int)SystemParameters.VirtualScreenHeight, bounds.Height);
        Assert.Equal(bounds.Width, bitmap.Width);
        Assert.Equal(bounds.Height, bitmap.Height);
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `dotnet test tests/ScreenBlur.Tests/ScreenBlur.Tests.csproj --filter ScreenCaptureServiceTests`
Expected: build error — `ScreenCaptureService` does not exist yet.

- [ ] **Step 3: Implement `ScreenCaptureService`**

Create `src/ScreenBlur/Services/ScreenCaptureService.cs`:

```csharp
using System.Drawing;
using System.Drawing.Imaging;
using System.Windows;

namespace ScreenBlur.Services;

public class ScreenCaptureService
{
    public Bitmap CaptureVirtualDesktop(out Rectangle bounds)
    {
        bounds = new Rectangle(
            (int)SystemParameters.VirtualScreenLeft,
            (int)SystemParameters.VirtualScreenTop,
            (int)SystemParameters.VirtualScreenWidth,
            (int)SystemParameters.VirtualScreenHeight);

        var bitmap = new Bitmap(bounds.Width, bounds.Height, PixelFormat.Format32bppArgb);

        using (var g = Graphics.FromImage(bitmap))
        {
            g.CopyFromScreen(bounds.Left, bounds.Top, 0, 0, bounds.Size);
        }

        return bitmap;
    }
}
```

- [ ] **Step 4: Implement `BitmapUtil`**

Create `src/ScreenBlur/Services/BitmapUtil.cs`:

```csharp
using System.Drawing;
using System.Drawing.Imaging;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace ScreenBlur.Services;

public static class BitmapUtil
{
    public static BitmapSource ToBitmapSource(Bitmap bitmap)
    {
        var bounds = new Rectangle(0, 0, bitmap.Width, bitmap.Height);
        var data = bitmap.LockBits(bounds, ImageLockMode.ReadOnly, System.Drawing.Imaging.PixelFormat.Format32bppArgb);

        try
        {
            return BitmapSource.Create(
                bitmap.Width, bitmap.Height,
                96, 96,
                PixelFormats.Bgra32,
                null,
                data.Scan0,
                data.Stride * bitmap.Height,
                data.Stride);
        }
        finally
        {
            bitmap.UnlockBits(data);
        }
    }

    public static Bitmap Crop(Bitmap source, Rectangle region)
    {
        return source.Clone(region, source.PixelFormat);
    }
}
```

- [ ] **Step 5: Run test to verify it passes**

Run: `dotnet test tests/ScreenBlur.Tests/ScreenBlur.Tests.csproj --filter ScreenCaptureServiceTests`
Expected: 1 test passes.

- [ ] **Step 6: Manual verification — visually confirm capture is correct**

This step needs eyes on a real screen, so it's manual rather than automated. Add a short-lived console check: create `tests/ScreenBlur.Tests/manual-capture-check.csx`-style throwaway is unnecessary — instead, temporarily add this to `src/ScreenBlur/App.xaml.cs`'s `OnStartup` (you will replace `OnStartup` entirely in Task 8, so this is safe to leave and overwrite):

```csharp
protected override void OnStartup(StartupEventArgs e)
{
    base.OnStartup(e);

    var service = new ScreenCaptureService();
    using var bitmap = service.CaptureVirtualDesktop(out _);
    var path = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "screenblur-manual-check.png");
    bitmap.Save(path, System.Drawing.Imaging.ImageFormat.Png);
    System.Diagnostics.Process.Start("explorer.exe", path);
    Shutdown();
}
```

Run: `dotnet run --project src/ScreenBlur/ScreenBlur.csproj`
Expected: Explorer/Photos opens showing a screenshot of your full desktop (all monitors if you have more than one, stitched together with correct relative positions). Confirm this looks right, then leave `OnStartup` as-is — it gets fully replaced in Task 8.

- [ ] **Step 7: Commit**

```bash
git add src/ScreenBlur/Services/ScreenCaptureService.cs src/ScreenBlur/Services/BitmapUtil.cs tests/ScreenBlur.Tests/ScreenCaptureServiceTests.cs src/ScreenBlur/App.xaml.cs
git commit -m "feat: add ScreenCaptureService (virtual desktop GDI capture) and BitmapUtil"
```

---

### Task 7: HotkeyService (Win32 global hotkey)

**Files:**
- Create: `src/ScreenBlur/Services/HotkeyService.cs`

**Interfaces:**
- Produces: `ScreenBlur.Services.HotkeyService` : `IDisposable`, constructor `HotkeyService()`, `.Register() -> bool` (registers Ctrl+Shift+S, returns false if the OS refuses — e.g. already claimed by another app), event `event Action? HotkeyPressed`.

This is Win32-interop/message-loop code that can't be meaningfully unit tested; it's verified manually in Step 2.

- [ ] **Step 1: Implement `HotkeyService`**

Create `src/ScreenBlur/Services/HotkeyService.cs`:

```csharp
using System;
using System.Runtime.InteropServices;
using System.Windows.Interop;

namespace ScreenBlur.Services;

public class HotkeyService : IDisposable
{
    private const int WM_HOTKEY = 0x0312;
    private const int HOTKEY_ID = 0x1000;
    private const uint MOD_CONTROL = 0x0002;
    private const uint MOD_SHIFT = 0x0004;
    private const uint VK_S = 0x53;

    [DllImport("user32.dll")]
    private static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

    [DllImport("user32.dll")]
    private static extern bool UnregisterHotKey(IntPtr hWnd, int id);

    private readonly HwndSource _source;
    private bool _registered;

    public event Action? HotkeyPressed;

    public HotkeyService()
    {
        var parameters = new HwndSourceParameters("ScreenBlurHotkeyWindow")
        {
            WindowStyle = 0,
            Width = 0,
            Height = 0,
            ParentWindow = new IntPtr(-3) // HWND_MESSAGE
        };

        _source = new HwndSource(parameters);
        _source.AddHook(WndProc);
    }

    public bool Register()
    {
        _registered = RegisterHotKey(_source.Handle, HOTKEY_ID, MOD_CONTROL | MOD_SHIFT, VK_S);
        return _registered;
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == WM_HOTKEY && wParam.ToInt32() == HOTKEY_ID)
        {
            HotkeyPressed?.Invoke();
            handled = true;
        }

        return IntPtr.Zero;
    }

    public void Dispose()
    {
        if (_registered)
        {
            UnregisterHotKey(_source.Handle, HOTKEY_ID);
        }

        _source.RemoveHook(WndProc);
        _source.Dispose();
        GC.SuppressFinalize(this);
    }
}
```

- [ ] **Step 2: Manual verification**

Temporarily wire it up in `src/ScreenBlur/App.xaml.cs`'s `OnStartup` (again, safe to leave — fully replaced in Task 8):

```csharp
protected override void OnStartup(StartupEventArgs e)
{
    base.OnStartup(e);

    var hotkeyService = new HotkeyService();
    hotkeyService.HotkeyPressed += () => System.Windows.MessageBox.Show("Hotkey fired!");
    var registered = hotkeyService.Register();
    if (!registered)
    {
        System.Windows.MessageBox.Show("Failed to register hotkey.");
    }
}
```

Run: `dotnet run --project src/ScreenBlur/ScreenBlur.csproj`, then press `Ctrl+Shift+S`.
Expected: a message box saying "Hotkey fired!" appears. Close it and the app (it has no tray icon yet, so use Task Manager or Alt+F4 won't work on a windowless app — end the `dotnet run` process from the terminal with Ctrl+C).

- [ ] **Step 3: Commit**

```bash
git add src/ScreenBlur/Services/HotkeyService.cs src/ScreenBlur/App.xaml.cs
git commit -m "feat: add HotkeyService wrapping Win32 RegisterHotKey for Ctrl+Shift+S"
```

---

### Task 8: App startup — tray icon, menu, hotkey wiring

**Files:**
- Modify: `src/ScreenBlur/App.xaml`
- Modify: `src/ScreenBlur/App.xaml.cs`

**Interfaces:**
- Consumes: `SettingsService` (Task 2), `HotkeyService` (Task 7).
- Produces: a running app with a tray icon and context menu (**New Capture**, **Settings**, **Exit**). `App` exposes no new public API — later tasks (10) will call into `StartCapture()`, so keep that method internal but referenced correctly from the tray menu handlers already wired here. `App.ShowToast(string message)` — a public method later tasks (11) call to surface toast/balloon messages.

- [ ] **Step 1: Replace `App.xaml`**

Replace the full contents of `src/ScreenBlur/App.xaml`:

```xml
<Application x:Class="ScreenBlur.App"
             xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
             xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
             xmlns:tb="clr-namespace:Hardcodet.Wpf.TaskbarNotification;assembly=Hardcodet.NotifyIcon.Wpf"
             ShutdownMode="OnExplicitShutdown">
    <Application.Resources>
        <tb:TaskbarIcon x:Key="TrayIcon" ToolTipText="ScreenBlur">
            <tb:TaskbarIcon.ContextMenu>
                <ContextMenu>
                    <MenuItem Header="New Capture" Click="NewCapture_Click" />
                    <MenuItem Header="Settings" Click="Settings_Click" />
                    <Separator />
                    <MenuItem Header="Exit" Click="Exit_Click" />
                </ContextMenu>
            </tb:TaskbarIcon.ContextMenu>
        </tb:TaskbarIcon>
    </Application.Resources>
</Application>
```

- [ ] **Step 2: Replace `App.xaml.cs`**

Replace the full contents of `src/ScreenBlur/App.xaml.cs`:

```csharp
using System;
using System.Windows;
using Hardcodet.Wpf.TaskbarNotification;
using ScreenBlur.Models;
using ScreenBlur.Services;
using ScreenBlur.Views;

namespace ScreenBlur;

public partial class App : Application
{
    private TaskbarIcon? _trayIcon;
    private HotkeyService? _hotkeyService;
    private SettingsService? _settingsService;
    private AppSettings? _settings;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        _settingsService = new SettingsService(SettingsService.GetDefaultConfigPath());
        _settings = _settingsService.LoadOrCreateDefault();

        _trayIcon = (TaskbarIcon)FindResource("TrayIcon");
        _trayIcon.Icon = System.Drawing.SystemIcons.Application;

        _hotkeyService = new HotkeyService();
        _hotkeyService.HotkeyPressed += StartCapture;

        if (!_hotkeyService.Register())
        {
            _trayIcon.ShowBalloonTip(
                "ScreenBlur",
                "Ctrl+Shift+S is already in use by another app. Use the tray icon's \"New Capture\" instead.",
                BalloonIcon.Warning);
        }
    }

    public void ShowToast(string message)
    {
        _trayIcon?.ShowBalloonTip("ScreenBlur", message, BalloonIcon.Info);
    }

    private void StartCapture()
    {
        Dispatcher.Invoke(() =>
        {
            var overlay = new OverlayWindow(_settings!, _settingsService!);
            overlay.ToastRequested += ShowToast;
            overlay.Show();
        });
    }

    private void NewCapture_Click(object sender, RoutedEventArgs e) => StartCapture();

    private void Settings_Click(object sender, RoutedEventArgs e)
    {
        var window = new SettingsWindow(_settingsService!, _settings!);
        window.ShowDialog();
    }

    private void Exit_Click(object sender, RoutedEventArgs e)
    {
        _hotkeyService?.Dispose();
        _trayIcon?.Dispose();
        Shutdown();
    }
}
```

Note: this references `OverlayWindow` (Task 10) and `SettingsWindow` (Task 9), which don't exist yet — the project won't build until those tasks are done. That's expected; Tasks 9 and 10 come next and the build is verified at the end of Task 10.

- [ ] **Step 3: Commit**

Hold this commit until Task 10 makes the project buildable again — commit App.xaml/App.xaml.cs together with Task 10's changes (see Task 10 Step 5).

---

### Task 9: SettingsWindow

**Files:**
- Modify: `src/ScreenBlur/Models/AppSettings.cs` (add `CopyPathOnSave` property)
- Create: `src/ScreenBlur/Views/SettingsWindow.xaml`
- Create: `src/ScreenBlur/Views/SettingsWindow.xaml.cs`

**Interfaces:**
- Consumes: `SettingsService` (Task 2), `AppSettings` (Task 2).
- Produces: `ScreenBlur.Views.SettingsWindow(SettingsService settingsService, AppSettings settings)` : `Window`. `AppSettings` gains a new property `bool CopyPathOnSave { get; set; } = true` — Task 11's Save action reads this to decide whether to also copy the saved file's path to the clipboard as text.

- [ ] **Step 1: Add `CopyPathOnSave` to `AppSettings`**

In `src/ScreenBlur/Models/AppSettings.cs`, add a new property alongside `SaveFolder`:

```csharp
public bool CopyPathOnSave { get; set; } = true;
```

The full class now reads:

```csharp
using System;
using System.IO;

namespace ScreenBlur.Models;

public class AppSettings
{
    public string SaveFolder { get; set; } = GetDefaultSaveFolder();
    public bool CopyPathOnSave { get; set; } = true;

    public static string GetDefaultSaveFolder()
    {
        var documents = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
        return Path.Combine(documents, "screen");
    }
}
```

No changes are needed in `SettingsService` — `JsonSerializer` picks up the new property automatically on both serialize and deserialize (missing property on an old settings.json just defaults to `true`, same as any first-run default).

- [ ] **Step 2: Create `SettingsWindow.xaml`**

Create `src/ScreenBlur/Views/SettingsWindow.xaml`:

```xml
<Window x:Class="ScreenBlur.Views.SettingsWindow"
        xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="ScreenBlur Settings" Height="180" Width="420"
        WindowStartupLocation="CenterScreen" ResizeMode="NoResize">
    <Grid Margin="12">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <TextBlock Grid.Row="0" Text="Save screenshots to:" Margin="0,0,0,6"/>

        <Grid Grid.Row="1">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <TextBox x:Name="FolderTextBox" Grid.Column="0" Margin="0,0,6,0" VerticalContentAlignment="Center"/>
            <Button x:Name="BrowseButton" Grid.Column="1" Content="Browse..." Click="BrowseButton_Click" Padding="10,4"/>
        </Grid>

        <CheckBox x:Name="CopyPathCheckBox" Grid.Row="2" Content="Copy file path to clipboard after saving" Margin="0,12,0,0"/>

        <StackPanel Grid.Row="4" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
            <Button x:Name="SaveButton" Content="Save" Width="80" Margin="0,0,8,0" Click="SaveButton_Click" IsDefault="True"/>
            <Button x:Name="CancelButton" Content="Cancel" Width="80" Click="CancelButton_Click" IsCancel="True"/>
        </StackPanel>
    </Grid>
</Window>
```

- [ ] **Step 3: Create `SettingsWindow.xaml.cs`**

Create `src/ScreenBlur/Views/SettingsWindow.xaml.cs`:

```csharp
using System.IO;
using System.Windows;
using Microsoft.Win32;
using ScreenBlur.Models;
using ScreenBlur.Services;

namespace ScreenBlur.Views;

public partial class SettingsWindow : Window
{
    private readonly SettingsService _settingsService;
    private readonly AppSettings _settings;

    public SettingsWindow(SettingsService settingsService, AppSettings settings)
    {
        InitializeComponent();
        _settingsService = settingsService;
        _settings = settings;
        FolderTextBox.Text = _settings.SaveFolder;
        CopyPathCheckBox.IsChecked = _settings.CopyPathOnSave;
    }

    private void BrowseButton_Click(object sender, RoutedEventArgs e)
    {
        var dialog = new OpenFolderDialog
        {
            InitialDirectory = Directory.Exists(FolderTextBox.Text) ? FolderTextBox.Text : AppSettings.GetDefaultSaveFolder(),
            Title = "Choose screenshot save folder"
        };

        if (dialog.ShowDialog() == true)
        {
            FolderTextBox.Text = dialog.FolderName;
        }
    }

    private void SaveButton_Click(object sender, RoutedEventArgs e)
    {
        _settings.SaveFolder = FolderTextBox.Text;
        _settings.CopyPathOnSave = CopyPathCheckBox.IsChecked ?? true;
        _settingsService.Save(_settings);
        Close();
    }

    private void CancelButton_Click(object sender, RoutedEventArgs e)
    {
        Close();
    }
}
```

Note: `Microsoft.Win32.OpenFolderDialog` is a .NET 8 WPF feature. If your SDK version doesn't have it (build error `OpenFolderDialog` not found), substitute a `System.Windows.Forms.FolderBrowserDialog` (add `<UseWindowsForms>true</UseWindowsForms>` to `ScreenBlur.csproj`) with equivalent `SelectedPath`/`ShowDialog()` usage.

- [ ] **Step 4: Commit**

Hold this commit until Task 10 makes the whole project buildable (see Task 10 Step 5) — `SettingsWindow` alone doesn't need anything from Task 10, but `App.xaml.cs` (Task 8) already references both, so the project won't build until both exist.

---

### Task 10: OverlayWindow — capture, dim, drag-to-select, cancel

**Files:**
- Create: `src/ScreenBlur/Views/OverlayWindow.xaml`
- Create: `src/ScreenBlur/Views/OverlayWindow.xaml.cs`

**Interfaces:**
- Consumes: `ScreenCaptureService` (Task 6), `BitmapUtil` (Task 6), `AppSettings`/`SettingsService` (Task 2).
- Produces: `ScreenBlur.Views.OverlayWindow(AppSettings settings, SettingsService settingsService)` : `Window`, event `event Action<string>? ToastRequested`. (Blur-box fields/toolbar wiring are added in Tasks 11–12; this task only needs selection + cancel to work.)

- [ ] **Step 1: Create `OverlayWindow.xaml`**

Create `src/ScreenBlur/Views/OverlayWindow.xaml`:

```xml
<Window x:Class="ScreenBlur.Views.OverlayWindow"
        xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None"
        AllowsTransparency="True"
        Background="Transparent"
        Topmost="True"
        ShowInTaskbar="False"
        ResizeMode="NoResize"
        KeyDown="OverlayWindow_KeyDown">
    <Canvas x:Name="RootCanvas">
        <Image x:Name="DimmedBackdrop" Stretch="None"/>
        <Rectangle x:Name="SelectionBorder" Stroke="White" StrokeThickness="1" Visibility="Collapsed" IsHitTestVisible="False"/>
        <Image x:Name="RevealImage" Stretch="None" Visibility="Collapsed" IsHitTestVisible="False"/>
        <TextBlock x:Name="SizeLabel" Foreground="White" Background="#AA000000" Padding="4,2" Visibility="Collapsed" IsHitTestVisible="False"/>
    </Canvas>
</Window>
```

- [ ] **Step 2: Create `OverlayWindow.xaml.cs`**

Create `src/ScreenBlur/Views/OverlayWindow.xaml.cs`:

```csharp
using System;
using System.Drawing;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using ScreenBlur.Models;
using ScreenBlur.Services;

namespace ScreenBlur.Views;

public partial class OverlayWindow : Window
{
    private readonly AppSettings _settings;
    private readonly SettingsService _settingsService;
    private readonly ScreenCaptureService _captureService = new();

    private Bitmap _fullCapture = null!;
    private Rectangle _virtualBounds;

    private bool _isDragging;
    protected bool SelectionLocked;
    private System.Windows.Point _dragStart;
    protected Int32Rect Selection;

    public event Action<string>? ToastRequested;

    public OverlayWindow(AppSettings settings, SettingsService settingsService)
    {
        InitializeComponent();
        _settings = settings;
        _settingsService = settingsService;

        _virtualBounds = new Rectangle(
            (int)SystemParameters.VirtualScreenLeft,
            (int)SystemParameters.VirtualScreenTop,
            (int)SystemParameters.VirtualScreenWidth,
            (int)SystemParameters.VirtualScreenHeight);

        Left = _virtualBounds.Left;
        Top = _virtualBounds.Top;
        Width = _virtualBounds.Width;
        Height = _virtualBounds.Height;

        Loaded += OverlayWindow_Loaded;
        MouseLeftButtonDown += OverlayWindow_MouseLeftButtonDown;
        MouseMove += OverlayWindow_MouseMove;
        MouseLeftButtonUp += OverlayWindow_MouseLeftButtonUp;
    }

    private void OverlayWindow_Loaded(object sender, RoutedEventArgs e)
    {
        _fullCapture = _captureService.CaptureVirtualDesktop(out _virtualBounds);
        var fullSource = BitmapUtil.ToBitmapSource(_fullCapture);

        DimmedBackdrop.Source = fullSource;
        DimmedBackdrop.Opacity = 0.55;
        DimmedBackdrop.Width = _virtualBounds.Width;
        DimmedBackdrop.Height = _virtualBounds.Height;

        var dimOverlay = new System.Windows.Shapes.Rectangle
        {
            Width = _virtualBounds.Width,
            Height = _virtualBounds.Height,
            Fill = Brushes.Black,
            Opacity = 0.35,
            IsHitTestVisible = false
        };
        Canvas.SetLeft(dimOverlay, 0);
        Canvas.SetTop(dimOverlay, 0);
        RootCanvas.Children.Insert(1, dimOverlay);

        Activate();
        Focus();
    }

    private void OverlayWindow_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (SelectionLocked)
        {
            return;
        }

        var position = e.GetPosition(RootCanvas);
        _isDragging = true;
        _dragStart = position;
        SelectionBorder.Visibility = Visibility.Visible;
        RevealImage.Visibility = Visibility.Visible;
        SizeLabel.Visibility = Visibility.Visible;
    }

    private void OverlayWindow_MouseMove(object sender, MouseEventArgs e)
    {
        if (!_isDragging)
        {
            return;
        }

        var position = e.GetPosition(RootCanvas);
        var rect = NormalizeRect(_dragStart, position);
        DrawSelection(rect);
    }

    private void OverlayWindow_MouseLeftButtonUp(object sender, MouseButtonEventArgs e)
    {
        if (!_isDragging)
        {
            return;
        }

        _isDragging = false;

        var position = e.GetPosition(RootCanvas);
        var rect = NormalizeRect(_dragStart, position);

        if (rect.Width < 4 || rect.Height < 4)
        {
            ClearSelection();
            return;
        }

        Selection = new Int32Rect((int)rect.X, (int)rect.Y, (int)rect.Width, (int)rect.Height);
        SelectionLocked = true;
        OnSelectionLocked(rect);
    }

    private void OnSelectionLocked(Rect selectionRect)
    {
        // Body replaced in Task 11 (toolbar) and extended in Task 12 (blur boxes).
    }

    protected static Rect NormalizeRect(System.Windows.Point a, System.Windows.Point b)
    {
        var x = Math.Min(a.X, b.X);
        var y = Math.Min(a.Y, b.Y);
        var width = Math.Abs(a.X - b.X);
        var height = Math.Abs(a.Y - b.Y);
        return new Rect(x, y, width, height);
    }

    private void DrawSelection(Rect rect)
    {
        Canvas.SetLeft(SelectionBorder, rect.X);
        Canvas.SetTop(SelectionBorder, rect.Y);
        SelectionBorder.Width = rect.Width;
        SelectionBorder.Height = rect.Height;

        var cropRegion = new Rectangle((int)rect.X, (int)rect.Y, Math.Max(1, (int)rect.Width), Math.Max(1, (int)rect.Height));
        cropRegion = Rectangle.Intersect(cropRegion, new Rectangle(0, 0, _fullCapture.Width, _fullCapture.Height));

        if (cropRegion.Width > 0 && cropRegion.Height > 0)
        {
            using var crop = BitmapUtil.Crop(_fullCapture, cropRegion);
            RevealImage.Source = BitmapUtil.ToBitmapSource(crop);
            RevealImage.Width = cropRegion.Width;
            RevealImage.Height = cropRegion.Height;
            Canvas.SetLeft(RevealImage, cropRegion.X);
            Canvas.SetTop(RevealImage, cropRegion.Y);
        }

        SizeLabel.Text = $"{(int)rect.Width} x {(int)rect.Height}";
        Canvas.SetLeft(SizeLabel, rect.X);
        Canvas.SetTop(SizeLabel, Math.Max(0, rect.Y - 20));
    }

    private void ClearSelection()
    {
        SelectionBorder.Visibility = Visibility.Collapsed;
        RevealImage.Visibility = Visibility.Collapsed;
        SizeLabel.Visibility = Visibility.Collapsed;
    }

    private void OverlayWindow_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape)
        {
            Close();
        }
    }

    protected Bitmap FullCapture => _fullCapture;
    protected Canvas Canvas => RootCanvas;

    protected override void OnClosed(EventArgs e)
    {
        base.OnClosed(e);
        _fullCapture?.Dispose();
    }
}
```

- [ ] **Step 3: Verify the full solution builds**

Run: `dotnet build ScreenBlur.sln`
Expected: `Build succeeded.` (this is the first point since Task 8 where every reference resolves: `App.xaml.cs` → `OverlayWindow`, `SettingsWindow`).

- [ ] **Step 4: Manual verification**

Run: `dotnet run --project src/ScreenBlur/ScreenBlur.csproj`. Press `Ctrl+Shift+S`.
Expected:
- The screen dims and freezes.
- Dragging the mouse reveals a crisp rectangle following the cursor, with a `WIDTH x HEIGHT` label above it.
- Releasing the mouse locks the selection (it stops updating on further mouse movement).
- Pressing `Esc` (before or after locking) closes the overlay back to the desktop.
- If you have multiple monitors, drag a selection that spans two of them and confirm it lines up correctly on both.

Exit the app via `Ctrl+C` in the terminal (no tray "Exit" reachable yet in a meaningful way since Settings/New Capture work but there's no way to distinguish — that's fine, tray Exit is verified fully once Task 11 is done and the whole flow is testable end-to-end).

- [ ] **Step 5: Commit**

```bash
git add src/ScreenBlur/App.xaml src/ScreenBlur/App.xaml.cs src/ScreenBlur/Models/AppSettings.cs src/ScreenBlur/Views/SettingsWindow.xaml src/ScreenBlur/Views/SettingsWindow.xaml.cs src/ScreenBlur/Views/OverlayWindow.xaml src/ScreenBlur/Views/OverlayWindow.xaml.cs
git commit -m "feat: add tray icon app shell, SettingsWindow, and OverlayWindow drag-to-select"
```

---

### Task 11: CaptureToolbar + Copy/Save/Cancel

**Files:**
- Create: `src/ScreenBlur/Views/CaptureToolbar.xaml`
- Create: `src/ScreenBlur/Views/CaptureToolbar.xaml.cs`
- Modify: `src/ScreenBlur/Views/OverlayWindow.xaml.cs`

**Interfaces:**
- Consumes: `CaptureComposer.Compose` (Task 5), `ScreenshotFileNameGenerator.Generate` (Task 3), `BitmapUtil` (Task 6), `AppSettings.CopyPathOnSave` (Task 9 — the Save branch reads this to decide whether to also copy the saved path to the clipboard as text).
- Produces: `ScreenBlur.Views.CaptureToolbar` : `UserControl` with events `BlurClicked`, `CopyClicked`, `SaveClicked`, `CancelClicked` (all `event Action?`). `OverlayWindow.OnSelectionLocked` now shows the toolbar and implements Copy/Save/Cancel.

- [ ] **Step 1: Create `CaptureToolbar.xaml`**

Create `src/ScreenBlur/Views/CaptureToolbar.xaml`:

```xml
<UserControl x:Class="ScreenBlur.Views.CaptureToolbar"
             xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
             xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
    <Border Background="#EE222222" CornerRadius="4" Padding="4">
        <StackPanel Orientation="Horizontal">
            <Button x:Name="BlurButton" Content="Blur" Margin="2" Padding="8,4" Click="BlurButton_Click"/>
            <Button x:Name="CopyButton" Content="Copy" Margin="2" Padding="8,4" Click="CopyButton_Click"/>
            <Button x:Name="SaveButton" Content="Save" Margin="2" Padding="8,4" Click="SaveButton_Click"/>
            <Button x:Name="CancelButton" Content="✕" Margin="2" Padding="8,4" Click="CancelButton_Click"/>
        </StackPanel>
    </Border>
</UserControl>
```

- [ ] **Step 2: Create `CaptureToolbar.xaml.cs`**

Create `src/ScreenBlur/Views/CaptureToolbar.xaml.cs`:

```csharp
using System;
using System.Windows;
using System.Windows.Controls;

namespace ScreenBlur.Views;

public partial class CaptureToolbar : UserControl
{
    public event Action? BlurClicked;
    public event Action? CopyClicked;
    public event Action? SaveClicked;
    public event Action? CancelClicked;

    public CaptureToolbar()
    {
        InitializeComponent();
    }

    private void BlurButton_Click(object sender, RoutedEventArgs e) => BlurClicked?.Invoke();
    private void CopyButton_Click(object sender, RoutedEventArgs e) => CopyClicked?.Invoke();
    private void SaveButton_Click(object sender, RoutedEventArgs e) => SaveClicked?.Invoke();
    private void CancelButton_Click(object sender, RoutedEventArgs e) => CancelClicked?.Invoke();
}
```

- [ ] **Step 3: Modify `OverlayWindow.xaml.cs`**

In `src/ScreenBlur/Views/OverlayWindow.xaml.cs`, add these `using` statements at the top:

```csharp
using System.Collections.Generic;
using System.Drawing.Imaging;
using System.IO;
```

Replace the `OnSelectionLocked` method (currently just a comment stub) with:

```csharp
private CaptureToolbar? _toolbar;
protected readonly List<BlurBox> BlurBoxes = new();

private void OnSelectionLocked(Rect selectionRect)
{
    _toolbar = new CaptureToolbar();
    _toolbar.BlurClicked += OnBlurClicked;
    _toolbar.CopyClicked += () => Export(copyToClipboard: true);
    _toolbar.SaveClicked += () => Export(copyToClipboard: false);
    _toolbar.CancelClicked += Close;

    Canvas.SetLeft(_toolbar, selectionRect.X);
    Canvas.SetTop(_toolbar, selectionRect.Y + selectionRect.Height + 6);
    RootCanvas.Children.Add(_toolbar);
}

private void OnBlurClicked()
{
    // Implemented in Task 12.
}

private void Export(bool copyToClipboard)
{
    using var regionCrop = BitmapUtil.Crop(FullCapture, new Rectangle(Selection.X, Selection.Y, Selection.Width, Selection.Height));
    using var final = CaptureComposer.Compose(regionCrop, BlurBoxes);

    if (copyToClipboard)
    {
        try
        {
            System.Windows.Clipboard.SetImage(BitmapUtil.ToBitmapSource(final));
            ToastRequested?.Invoke("Copied to clipboard.");
        }
        catch (System.Runtime.InteropServices.ExternalException ex)
        {
            ToastRequested?.Invoke($"Could not copy to clipboard: {ex.Message}");
            return;
        }
    }
    else
    {
        try
        {
            Directory.CreateDirectory(_settings.SaveFolder);
            var fileName = ScreenshotFileNameGenerator.Generate(DateTime.Now);
            var path = Path.Combine(_settings.SaveFolder, fileName);
            final.Save(path, ImageFormat.Png);

            if (_settings.CopyPathOnSave)
            {
                try
                {
                    System.Windows.Clipboard.SetText(path);
                }
                catch (System.Runtime.InteropServices.ExternalException)
                {
                    // Save itself already succeeded; a clipboard failure here is not worth
                    // blocking on or reporting as an error — the file is safely on disk.
                }
            }

            ToastRequested?.Invoke($"Saved to {path}");
        }
        catch (Exception ex) when (ex is UnauthorizedAccessException or IOException)
        {
            ToastRequested?.Invoke($"Could not save screenshot: {ex.Message}");
            return;
        }
    }

    Close();
}
```

Also add `using ScreenBlur.Models;` if not already present (it was added in Task 10's file, confirm it's there), since `BlurBoxes` is a `List<BlurBox>`.

- [ ] **Step 4: Verify the solution builds**

Run: `dotnet build ScreenBlur.sln`
Expected: `Build succeeded.`

- [ ] **Step 5: Manual verification**

Run: `dotnet run --project src/ScreenBlur/ScreenBlur.csproj`. Press `Ctrl+Shift+S`, drag a selection.
Expected:
- After releasing the mouse, a toolbar with **Blur / Copy / Save / ✕** appears just below the selection.
- Click **Copy**: overlay closes immediately; paste into Paint/anywhere that accepts image paste and confirm the pasted image matches your selection. A tray balloon shows "Copied to clipboard."
- Repeat, click **Save**: overlay closes immediately; a tray balloon shows the save path; confirm `Documents\screen\screenshot_<timestamp>.png` exists and matches your selection. Confirm the `screen` folder was auto-created if it didn't exist before. Paste (Ctrl+V) into a text field (e.g. Notepad) and confirm the full saved file path was copied as text (this is the `CopyPathOnSave` default-on behavior from Task 9 — toggling it off in Settings and repeating Save should leave the clipboard untouched).
- Repeat, click **✕**: overlay closes with no clipboard change and no new file.
- From the tray icon, confirm **New Capture**, **Settings**, and **Exit** all work as expected (Exit fully quits the app — tray icon disappears).

- [ ] **Step 6: Commit**

```bash
git add src/ScreenBlur/Views/CaptureToolbar.xaml src/ScreenBlur/Views/CaptureToolbar.xaml.cs src/ScreenBlur/Views/OverlayWindow.xaml.cs
git commit -m "feat: add capture toolbar with Copy/Save/Cancel actions and toast feedback"
```

---

### Task 12: Blur box tool

**Files:**
- Modify: `src/ScreenBlur/Views/OverlayWindow.xaml.cs`

**Interfaces:**
- Consumes: `BlurService.ApplyBlur` (Task 4), `BlurBox` (Task 5), `CaptureComposer.Compose` (Task 5, already wired via `Export` in Task 11).
- Produces: no new public interface — `OnBlurClicked` now arms blur-box placement; placed boxes populate `BlurBoxes` (already consumed by `Export`).

- [ ] **Step 1: Modify `OverlayWindow.xaml.cs`**

Add these fields near the other private fields (after `protected readonly List<BlurBox> BlurBoxes = new();`):

```csharp
private bool _blurModeArmed;
private bool _isDraggingBlurBox;
private System.Windows.Point _blurDragStart;
private System.Windows.Shapes.Rectangle? _pendingBlurRect;
```

Replace `OnBlurClicked` with:

```csharp
private void OnBlurClicked()
{
    _blurModeArmed = true;
}
```

Update `OverlayWindow_MouseLeftButtonDown` to check for blur-box dragging first — replace its body with:

```csharp
private void OverlayWindow_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
{
    var position = e.GetPosition(RootCanvas);

    if (SelectionLocked && _blurModeArmed && IsInsideSelection(position))
    {
        _isDraggingBlurBox = true;
        _blurDragStart = position;
        return;
    }

    if (SelectionLocked)
    {
        return;
    }

    _isDragging = true;
    _dragStart = position;
    SelectionBorder.Visibility = Visibility.Visible;
    RevealImage.Visibility = Visibility.Visible;
    SizeLabel.Visibility = Visibility.Visible;
}
```

Update `OverlayWindow_MouseMove` — replace its body with:

```csharp
private void OverlayWindow_MouseMove(object sender, MouseEventArgs e)
{
    var position = e.GetPosition(RootCanvas);

    if (_isDraggingBlurBox)
    {
        UpdateBlurDragPreview(position);
        return;
    }

    if (!_isDragging)
    {
        return;
    }

    var rect = NormalizeRect(_dragStart, position);
    DrawSelection(rect);
}
```

Update `OverlayWindow_MouseLeftButtonUp` — replace its body with:

```csharp
private void OverlayWindow_MouseLeftButtonUp(object sender, MouseButtonEventArgs e)
{
    var position = e.GetPosition(RootCanvas);

    if (_isDraggingBlurBox)
    {
        _isDraggingBlurBox = false;
        CommitBlurBox(position);
        return;
    }

    if (!_isDragging)
    {
        return;
    }

    _isDragging = false;

    var rect = NormalizeRect(_dragStart, position);

    if (rect.Width < 4 || rect.Height < 4)
    {
        ClearSelection();
        return;
    }

    Selection = new Int32Rect((int)rect.X, (int)rect.Y, (int)rect.Width, (int)rect.Height);
    SelectionLocked = true;
    OnSelectionLocked(rect);
}
```

Add these new methods (place them near `DrawSelection`):

```csharp
private bool IsInsideSelection(System.Windows.Point point)
{
    return point.X >= Selection.X && point.X <= Selection.X + Selection.Width &&
           point.Y >= Selection.Y && point.Y <= Selection.Y + Selection.Height;
}

private void UpdateBlurDragPreview(System.Windows.Point current)
{
    var rect = NormalizeRect(_blurDragStart, current);

    if (_pendingBlurRect is null)
    {
        _pendingBlurRect = new System.Windows.Shapes.Rectangle
        {
            Stroke = Brushes.Yellow,
            StrokeThickness = 1,
            Fill = new SolidColorBrush(Color.FromArgb(120, 200, 200, 200))
        };
        RootCanvas.Children.Add(_pendingBlurRect);
    }

    Canvas.SetLeft(_pendingBlurRect, rect.X);
    Canvas.SetTop(_pendingBlurRect, rect.Y);
    _pendingBlurRect.Width = rect.Width;
    _pendingBlurRect.Height = rect.Height;
}

private void CommitBlurBox(System.Windows.Point end)
{
    if (_pendingBlurRect is null)
    {
        return;
    }

    var rect = NormalizeRect(_blurDragStart, end);
    RootCanvas.Children.Remove(_pendingBlurRect);
    _pendingBlurRect = null;
    _blurModeArmed = false;

    if (rect.Width < 4 || rect.Height < 4)
    {
        return;
    }

    var box = new BlurBox
    {
        X = (int)(rect.X - Selection.X),
        Y = (int)(rect.Y - Selection.Y),
        Width = (int)rect.Width,
        Height = (int)rect.Height,
        Radius = 12
    };

    BlurBoxes.Add(box);
    RenderBlurBox(box, rect);
}

private void RenderBlurBox(BlurBox box, Rect screenRect)
{
    using var regionCrop = BitmapUtil.Crop(FullCapture, new Rectangle(Selection.X, Selection.Y, Selection.Width, Selection.Height));
    using var blurred = BlurService.ApplyBlur(regionCrop, box.ToRectangle(), box.Radius);
    using var boxCrop = BitmapUtil.Crop(blurred, box.ToRectangle());

    var preview = new System.Windows.Controls.Image
    {
        Source = BitmapUtil.ToBitmapSource(boxCrop),
        Width = box.Width,
        Height = box.Height
    };

    preview.MouseWheel += (_, args) =>
    {
        box.Radius = Math.Clamp(box.Radius + (args.Delta > 0 ? 2 : -2), 1, 40);
        RootCanvas.Children.Remove(preview);
        RenderBlurBox(box, screenRect);
        args.Handled = true;
    };

    preview.MouseRightButtonDown += (_, args) =>
    {
        BlurBoxes.Remove(box);
        RootCanvas.Children.Remove(preview);
        args.Handled = true;
    };

    Canvas.SetLeft(preview, screenRect.X);
    Canvas.SetTop(preview, screenRect.Y);
    RootCanvas.Children.Add(preview);
}
```

Note: `RenderBlurBox` re-adds a fresh `Image` each time the radius changes via scroll (removing the old one first), which keeps the closure state (`box`, `screenRect`) consistent without needing to track/replace event handlers on a mutated element.

- [ ] **Step 2: Verify the solution builds**

Run: `dotnet build ScreenBlur.sln`
Expected: `Build succeeded.`

- [ ] **Step 3: Manual verification**

Run: `dotnet run --project src/ScreenBlur/ScreenBlur.csproj`. Press `Ctrl+Shift+S`, drag a selection over something with visible detail (e.g. text).
Expected:
- Click **Blur** on the toolbar, then drag a smaller rectangle inside the locked selection.
- On release, that area visibly blurs (default strength) and the toolbar's Blur mode is no longer armed (dragging elsewhere inside the selection does nothing until Blur is clicked again).
- Hover the blurred box and scroll the mouse wheel: the blur strength visibly increases/decreases.
- Right-click the blurred box: it's removed, showing the crisp original again.
- Add two separate blur boxes, then click **Copy**: paste the result and confirm both blurred areas are present and other areas are untouched.
- Add a blur box, then click **Save**: open the saved PNG and confirm the blur is baked into the file.

- [ ] **Step 4: Commit**

```bash
git add src/ScreenBlur/Views/OverlayWindow.xaml.cs
git commit -m "feat: add blur box tool with scroll-to-adjust strength and right-click remove"
```

---

### Task 13: Publish as a self-contained single .exe

**Files:**
- Modify: `src/ScreenBlur/ScreenBlur.csproj`

**Interfaces:**
- Produces: a `dotnet publish` command that outputs one self-contained `ScreenBlur.exe` with no external `.dll`s needed at runtime.

- [ ] **Step 1: Add publish properties to `ScreenBlur.csproj`**

Open `src/ScreenBlur/ScreenBlur.csproj`. Inside the existing `<PropertyGroup>` (the one with `<TargetFramework>`), add:

```xml
<RuntimeIdentifier>win-x64</RuntimeIdentifier>
<SelfContained>true</SelfContained>
<PublishSingleFile>true</PublishSingleFile>
<IncludeNativeLibrariesForSelfExtract>true</IncludeNativeLibrariesForSelfExtract>
<InvariantGlobalization>true</InvariantGlobalization>
```

- [ ] **Step 2: Publish**

Run:

```bash
dotnet publish src/ScreenBlur/ScreenBlur.csproj -c Release
```

Expected: build succeeds; output includes a single `ScreenBlur.exe` at `src/ScreenBlur/bin/Release/net8.0-windows/win-x64/publish/ScreenBlur.exe`.

- [ ] **Step 3: Manual verification**

Copy `ScreenBlur.exe` alone to a different folder (e.g. Desktop) and double-click it directly (not via `dotnet run`).
Expected:
- App starts with no console window, tray icon appears.
- `Ctrl+Shift+S` opens the overlay; full capture/blur/Copy/Save flow works exactly as in Task 12's manual verification, with no additional files alongside the `.exe`.
- Settings window opens and persists changes.
- Exiting via the tray menu fully quits (check Task Manager — no lingering `ScreenBlur.exe` process).

- [ ] **Step 4: Commit**

```bash
git add src/ScreenBlur/ScreenBlur.csproj
git commit -m "build: publish ScreenBlur as a self-contained single win-x64 executable"
```

---

## Post-plan follow-ups (not in scope here, noted for the user)

- Resize/reposition of placed blur boxes after the fact (see the deviation note above).
- User-configurable hotkey.
- Annotation tools (arrows, text, shapes).
