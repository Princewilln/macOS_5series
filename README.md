# macOS_5series

# PLEASE READ THIS DOCUMENT!!!!

# Engineers may need to modify scripts or tweak your environment if script does not work as shipped, as HERO-Lab cannot explicitly have all configs/setup in your environment. This has been tested and validated to work on PRO and AIR Apple OS's in our Lab.

Silent macOS deployment package for setting HP 5 Series monitor AI Noise Cancellation to OFF.



https://github.com/user-attachments/assets/d893cafb-d17e-4fd9-aa99-2739bb52f45a



Target OSD setting:

```text
Menu > Audio > Microphone > AI Noise Cancellation = OFF
```

## What This Package Does

The package sends the HP monitor VCP command:

```text
VCP 0xE8 = 0x3300
```

It includes two macOS display-control paths:

```text
Apple Silicon: DCPAVServiceProxy / IOAVServiceWriteI2C
Intel/classic: IOFramebuffer / IOI2CSendRequest
```

No MacBook-specific serial numbers, usernames, display IDs, framebuffer IDs, or laptop model values are hardcoded.

The included defaults are HP monitor/control defaults:

```text
Supported monitor tokens: 534pm 527pm 524pm
AI Noise OFF command:    VCP 0xE8 = 0x3300
```

These can be changed in:

```text
config.env
```

## Files

```text
Install-AINoiseCancellationSilent-SystemDeploy.zsh
SetAINoiseOff.zsh
Test-DeployementReady.zsh
Uninstall-AllNoiseCancellationSilent.zsh
config.env
hp-vcp-set
hp-vcp-set.c
hp-vcp-set-apple-silicon
hp-vcp-set-apple-silicon.m
```

## Test Before Installing

```zsh
cd /path/to/macOS_5series
sudo /bin/zsh ./Test-DeploymentReady.zsh
```

Successful result:

```text
DEPLOYMENT READY: YES
```

## Install

```zsh
cd /path/to/macOS_5series
sudo /bin/zsh ./Install-AINoiseCancellationSilent-SystemDeploy.zsh
```

Installed paths:

```text
/Library/Application Support/HP5SeriesAINoiseSilent
/Library/Logs/HP5SeriesAINoiseSilent
/Library/LaunchDaemons/com.hp.hp5series.ainoisecancellation.off.plist
```

The LaunchDaemon runs at load and every 300 seconds.

## Force Immediate Run

```zsh
sudo /bin/zsh /Library/Application\ Support/HP5SeriesAINoiseSilent/SetAINoiseOff.zsh
```

## Check Logs

```zsh
sudo /bin/zsh -c 'tail -n 80 /Library/Logs/HP5SeriesAINoiseSilent/SetAINoiseOff.log'
sudo /bin/zsh -c 'launchctl print system/com.hp.hp5series.ainoisecancellation.off'
```

## Uninstall

```zsh
cd /path/to/macOS_5series
sudo /bin/zsh ./Uninstall-AllNoiseCancellationSilent.zsh
```

The uninstaller also removes previous install artifacts if they are present.

## Important Limitation

This package is designed to work across Intel and Apple Silicon Macs where macOS exposes a writable DDC/CI path to a supported HP 5 Series monitor. Some docks, adapters, HDMI paths, very old macOS versions, or future macOS changes may block DDC/CI.
