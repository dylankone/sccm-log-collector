# SCCM Failed-Deployment Log Collector

A lightweight **PowerShell + Batch** toolkit that turns a bootable Windows PE / SCCM USB drive into an automated **failed-deployment log collector**—capturing Task Sequence, CCM, Panther, DISM, CBS, and SetupAPI logs cleanly by device serial number and timestamp.

---

## Included Scripts

- **`Build-LogCollectorUSB.ps1`** (`Run-Builder.cmd`): Builds/configures a WinPE log-collector USB (`winpeshl.ini` / `Collect-SCCMLogs.cmd`).
- **`Convert-CurrentUSB-To-Collector.ps1`** (`Run-Convert-Kingston.cmd`): Safely converts an existing SCCM boot USB into a log collector (automatically backing up the original `boot.wim` to `.\backup\boot.wim.sccm_bak` first).
- **`Collect-SCCMLogs.cmd`**: Runs inside WinPE (`X:\Windows\System32\Collect-SCCMLogs.cmd`) to collect logs from `X:` (WinPE) and all detected Windows drives into `CollectedLogs\<HOSTNAME>_<SERIAL>_<DATE>_<TIME>\` (reads `OSDComputerName` or the offline `SYSTEM` registry hive, falling back to `<SERIAL>_<DATE>_<TIME>` if unavailable):
  - `X:\Windows\Temp\SMSTSLog` & `X:\_SMSTaskSequence\Logs`
  - `<Drive>:\_SMSTaskSequence\Logs`
  - `<Drive>:\Windows\CCM\Logs`, `System32\CCM\Logs`, `SysWOW64\CCM\Logs`
  - `<Drive>:\Windows\Temp\SMSTSLog`
  - `<Drive>:\Windows\Panther`, `Windows\Logs\DISM`, `Windows\Logs\CBS`, `Windows\Debug` (including `NetSetup.LOG`), `Windows\Inf\setupapi.dev.log`

---

## Usage

1. Run **`Run-Builder.cmd`** (or **`Run-Convert-Kingston.cmd`** to convert an existing SCCM boot USB while preserving a `boot.wim` backup) as Administrator on a technician workstation.
2. Boot the failed target machine from the USB drive—WinPE automatically launches `Collect-SCCMLogs.cmd` and saves the full log bundle to `CollectedLogs\<SERIAL>_<DATE>_<TIME>\` on the USB.

---

*Built by [Dylan Kone](https://github.com/dylankone) · [LinkedIn](https://www.linkedin.com/in/dylankone/)*
