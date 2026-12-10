# Version: ALF Lab Builder 2.1.13
# Display changes are optional. Resolution applies only to the current desktop session;
# the display timeout is saved in the active power plan (powercfg /change monitor-timeout-ac|dc).

$ALFDisplayNativeSource = @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
namespace ALFLab {
    public static class GuestDisplay {
        // DEVMODEW is 220 bytes; only its size, fields and dimensions are changed.
        [StructLayout(LayoutKind.Explicit, Size = 220)]
        public struct DeviceMode {
            [FieldOffset(68)] public ushort Size;
            [FieldOffset(72)] public uint Fields;
            [FieldOffset(172)] public int Width;
            [FieldOffset(176)] public int Height;
        }
        [DllImport("user32.dll", EntryPoint = "EnumDisplaySettingsW", CharSet = CharSet.Unicode, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool EnumDisplaySettings(string device, int mode, ref DeviceMode settings);
        [DllImport("user32.dll", EntryPoint = "ChangeDisplaySettingsW", CharSet = CharSet.Unicode)]
        private static extern int ChangeDisplaySettings(ref DeviceMode settings, uint flags);
        [DllImport("user32.dll")]
        private static extern int GetSystemMetrics(int index);
        private static DeviceMode ReadMode() {
            DeviceMode mode = new DeviceMode();
            mode.Size = 220;
            if (!EnumDisplaySettings(null, -1, ref mode))
                throw new Win32Exception(Marshal.GetLastWin32Error(), "Cannot read the current display mode.");
            return mode;
        }
        public static int[] GetSize() {
            DeviceMode mode = ReadMode();
            return new int[] { mode.Width, mode.Height };
        }
        public static bool IsRemoteSession() { return GetSystemMetrics(0x1000) != 0; }
        public static int SetSize(int width, int height) {
            DeviceMode mode = ReadMode();
            mode.Width = width;
            mode.Height = height;
            mode.Fields = 0x180000;
            int result = ChangeDisplaySettings(ref mode, 2);
            return result == 0 ? ChangeDisplaySettings(ref mode, 0) : result;
        }
        [DllImport("powrprof.dll")]
        private static extern uint PowerGetActiveScheme(IntPtr rootPowerKey, out IntPtr activePolicyGuid);
        [DllImport("powrprof.dll")]
        private static extern uint PowerReadACValueIndex(IntPtr rootPowerKey, ref Guid schemeGuid, ref Guid subGroupGuid, ref Guid settingGuid, out uint value);
        [DllImport("kernel32.dll")]
        private static extern IntPtr LocalFree(IntPtr memory);
        // Active power plan > Display > Turn off display after (plugged in), in seconds; 0 = never.
        public static int GetDisplayTimeoutSeconds() {
            IntPtr active;
            uint result = PowerGetActiveScheme(IntPtr.Zero, out active);
            if (result != 0) throw new Win32Exception((int)result, "Cannot read the active power plan.");
            try {
                Guid scheme = (Guid)Marshal.PtrToStructure(active, typeof(Guid));
                Guid display = new Guid("7516b95f-f776-4464-8c53-06167f40cc99");
                Guid timeout = new Guid("3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e");
                uint seconds;
                result = PowerReadACValueIndex(IntPtr.Zero, ref scheme, ref display, ref timeout, out seconds);
                if (result != 0) throw new Win32Exception((int)result, "Cannot read the display timeout.");
                return (int)seconds;
            }
            finally { LocalFree(active); }
        }
    }
}
'@
$ALFGuestDisplaySizes = @('1600x900', '1920x1080')

function Initialize-ALFGuestDisplay {
    if (-not ('ALFLab.GuestDisplay' -as [type])) { Add-Type -TypeDefinition $ALFDisplayNativeSource -ErrorAction Stop }
}
function Get-ALFGuestDisplaySize {
    Initialize-ALFGuestDisplay
    return [ALFLab.GuestDisplay]::GetSize()
}
function Test-ALFGuestRemoteDisplay {
    Initialize-ALFGuestDisplay
    return [ALFLab.GuestDisplay]::IsRemoteSession()
}
function Invoke-ALFGuestDisplayChange([int]$Width, [int]$Height) {
    Initialize-ALFGuestDisplay
    return [ALFLab.GuestDisplay]::SetSize($Width, $Height)
}
function Set-ALFGuestDisplayResolution([string]$Role, [int]$Width = 1600, [int]$Height = 900) {
    if ($Role -notin 'DC', 'Admin') { throw 'The display option is only available on the DC and admin station.' }
    $label = "$Width x $Height"
    if ("${Width}x$Height" -notin $ALFGuestDisplaySizes) { throw "$label is not one of the offered sizes (1600 x 900, 1920 x 1080)." }
    $size = @(Get-ALFGuestDisplaySize)
    if ($size.Count -ne 2) { throw 'Windows did not return a valid desktop size.' }
    if ($size[0] -eq $Width -and $size[1] -eq $Height) { return "Desktop is already $label." }
    if (Test-ALFGuestRemoteDisplay) {
        throw "This resolution is controlled by RDP or VMConnect enhanced session. Select $label in the connection client."
    }
    $result = Invoke-ALFGuestDisplayChange $Width $Height
    if ($result -ne 0) {
        $reason = switch ($result) {
            -2 { "$label is not supported by this display adapter." }
            1 { 'Windows requires a restart to apply this display mode.' }
            default { "Windows rejected the display change (code $result)." }
        }
        throw $reason
    }
    $size = @(Get-ALFGuestDisplaySize)
    if ($size.Count -ne 2 -or $size[0] -ne $Width -or $size[1] -ne $Height) { throw "Windows did not apply the requested $label resolution." }
    return "Desktop set to $label for this session."
}
function Get-ALFGuestDisplayTimeoutMinutes {
    Initialize-ALFGuestDisplay
    return [int][Math]::Floor([ALFLab.GuestDisplay]::GetDisplayTimeoutSeconds() / 60)
}
function Invoke-ALFGuestPowerCfg([string[]]$Arguments) {
    $output = & powercfg.exe @Arguments 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { throw "powercfg $($Arguments -join ' ') failed (exit $LASTEXITCODE): $($output.Trim())" }
}
function Format-ALFGuestDisplayTimeout([int]$Minutes) {
    if ($Minutes -le 0) { return 'never' }
    if ($Minutes % 60 -eq 0) { $hours = $Minutes / 60; return "$hours hour$(if ($hours -ne 1) { 's' })" }
    return "$Minutes minute$(if ($Minutes -ne 1) { 's' })"
}
function Set-ALFGuestDisplayTimeout([string]$Role, [int]$Minutes = 120) {
    if ($Role -notin 'DC', 'Admin') { throw 'The display option is only available on the DC and admin station.' }
    if ($Minutes -lt 1) { throw 'The display timeout must be at least one minute.' }
    $wanted = Format-ALFGuestDisplayTimeout $Minutes
    $before = Get-ALFGuestDisplayTimeoutMinutes
    if ($before -eq $Minutes) { return "Turn off the display is already $wanted (active power plan)." }
    Invoke-ALFGuestPowerCfg @('/change', 'monitor-timeout-ac', "$Minutes")
    Invoke-ALFGuestPowerCfg @('/change', 'monitor-timeout-dc', "$Minutes")
    $after = Get-ALFGuestDisplayTimeoutMinutes
    if ($after -ne $Minutes) { throw "Windows did not apply the display timeout; it is still $(Format-ALFGuestDisplayTimeout $after)." }
    return "Turn off the display set to $wanted (was $(Format-ALFGuestDisplayTimeout $before)) in the active power plan."
}
