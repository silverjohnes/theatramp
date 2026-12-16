param()
$ErrorActionPreference = "Stop"

$source = @"
using System;
using System.Runtime.InteropServices;

namespace TheatrampSysVol
{
    [ComImport]
    [Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    internal class MMDeviceEnumeratorComObject
    {
    }

    [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDeviceEnumerator
    {
        int EnumAudioEndpoints(int dataFlow, int stateMask, out IntPtr devices);
        int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice endpoint);
    }

    [Guid("D666063F-1587-4E43-81F1-B948E807363F")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDevice
    {
        int Activate(ref Guid iid, int dwClsCtx, IntPtr pActivationParams,
                     [MarshalAs(UnmanagedType.IUnknown)] out object ppInterface);
    }

    [Guid("5CDF2C82-841E-4546-9722-0CF74078229A")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioEndpointVolume
    {
        int RegisterControlChangeNotify(IntPtr pNotify);
        int UnregisterControlChangeNotify(IntPtr pNotify);
        int GetChannelCount(out uint pnChannelCount);
        int SetMasterVolumeLevel(float fLevelDB, Guid pguidEventContext);
        int SetMasterVolumeLevelScalar(float fLevel, Guid pguidEventContext);
        int GetMasterVolumeLevel(out float pfLevelDB);
        int GetMasterVolumeLevelScalar(out float pfLevel);
    }

    public static class Volume
    {
        private static IAudioEndpointVolume endpoint;

        private static IAudioEndpointVolume Endpoint()
        {
            if (endpoint != null) return endpoint;
            IMMDeviceEnumerator enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumeratorComObject());
            IMMDevice device;
            Marshal.ThrowExceptionForHR(enumerator.GetDefaultAudioEndpoint(0, 0, out device));
            Guid iid = typeof(IAudioEndpointVolume).GUID;
            object obj;
            Marshal.ThrowExceptionForHR(device.Activate(ref iid, 23, IntPtr.Zero, out obj));
            endpoint = (IAudioEndpointVolume)obj;
            return endpoint;
        }

        public static float GetScalar()
        {
            float value;
            Marshal.ThrowExceptionForHR(Endpoint().GetMasterVolumeLevelScalar(out value));
            if (value < 0f) value = 0f;
            if (value > 1f) value = 1f;
            return value;
        }

        public static void SetScalar(float value)
        {
            if (value < 0f) value = 0f;
            if (value > 1f) value = 1f;
            try
            {
                Marshal.ThrowExceptionForHR(Endpoint().SetMasterVolumeLevelScalar(value, Guid.Empty));
            }
            catch
            {
                endpoint = null;
                Marshal.ThrowExceptionForHR(Endpoint().SetMasterVolumeLevelScalar(value, Guid.Empty));
            }
        }
    }
}
"@

try {
    Add-Type -TypeDefinition $source -Language CSharp
} catch {
    [Console]::Out.WriteLine("ERR " + $_.Exception.Message)
    [Console]::Out.Flush()
    exit 1
}

[Console]::Out.WriteLine("READY")
[Console]::Out.Flush()

while ($true) {
    $line = [Console]::In.ReadLine()
    if ($line -eq $null) { break }
    $line = $line.Trim()
    if ($line.Length -eq 0) { continue }
    try {
        if ($line -eq "get") {
            $v = [TheatrampSysVol.Volume]::GetScalar()
            [Console]::Out.WriteLine("V " + $v.ToString("0.0000", [System.Globalization.CultureInfo]::InvariantCulture))
        } elseif ($line.StartsWith("set ")) {
            $raw = $line.Substring(4).Replace(",", ".")
            $v = [double]::Parse($raw, [System.Globalization.CultureInfo]::InvariantCulture)
            if ($v -lt 0) { $v = 0 }
            if ($v -gt 1) { $v = 1 }
            [TheatrampSysVol.Volume]::SetScalar([float]$v)
            $now = [TheatrampSysVol.Volume]::GetScalar()
            [Console]::Out.WriteLine("V " + $now.ToString("0.0000", [System.Globalization.CultureInfo]::InvariantCulture))
        }
    } catch {
        [Console]::Out.WriteLine("ERR " + $_.Exception.Message)
    }
    [Console]::Out.Flush()
}
