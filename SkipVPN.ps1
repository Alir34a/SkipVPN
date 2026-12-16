# Auto-elevate to Administrator if not already running as Admin
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $exePath = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    if ($exePath -like "*powershell.exe" -or $exePath -like "*pwsh.exe") {
        $extraArgs = if ($args.Count -gt 0) { " " + ($args -join " ") } else { "" }
        Start-Process -FilePath $exePath -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`"$extraArgs"
    } else {
        $argStr = if ($args.Count -gt 0) { $args -join " " } else { "" }
        Start-Process -FilePath $exePath -Verb RunAs -ArgumentList $argStr
    }
    exit
}

# --- Single-Instance Lock ---
$createdNew = $false
$script:AppMutex = New-Object System.Threading.Mutex($true, "Global\SkipVPN_SingleInstance_Mutex", [ref]$createdNew)
$ShowSignalEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, "Global\SkipVPN_ShowWindow_Event")

if (-not $createdNew) {
    $ShowSignalEvent.Set() | Out-Null
    exit
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing

# Native Win32 API for ultra-fast route lookup
Add-Type -TypeDefinition @"
using System;
using System.Net;
using System.Runtime.InteropServices;

public class NativeNet {
    [DllImport("iphlpapi.dll", SetLastError = true)]
    public static extern int GetBestInterface(uint DestAddr, out uint BestIfIndex);

    public static int GetInterfaceForIP(string ipString) {
        IPAddress ip;
        if (!IPAddress.TryParse(ipString, out ip)) return -1;
        byte[] bytes = ip.GetAddressBytes();
        uint destAddr = BitConverter.ToUInt32(bytes, 0);
        uint bestIfIndex = 0;
        int result = GetBestInterface(destAddr, out bestIfIndex);
        return (result == 0) ? (int)bestIfIndex : -1;
    }
}
"@

# --- Custom Vector Icon Generator ---
function New-AppIcon {
    $bmp = New-Object System.Drawing.Bitmap(32, 32)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias

    $bgBrush   = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 30, 30, 46))
    $borderPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 137, 180, 250), 2)
    $g.FillEllipse($bgBrush, 1, 1, 29, 29)
    $g.DrawEllipse($borderPen, 1, 1, 29, 29)

    $bluePen  = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 137, 180, 250), 3)
    $greenPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 166, 227, 161), 3)
    $bluePen.StartCap  = [System.Drawing.Drawing2D.LineCap]::Round
    $bluePen.EndCap    = [System.Drawing.Drawing2D.LineCap]::Round
    $greenPen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $greenPen.EndCap   = [System.Drawing.Drawing2D.LineCap]::Round

    $g.DrawLine($bluePen, 7, 16, 15, 16)
    $g.DrawLine($bluePen, 15, 16, 23, 9)
    $g.DrawLine($greenPen, 15, 16, 23, 23)

    $hIcon = $bmp.GetHicon()
    $icon = [System.Drawing.Icon]::FromHandle($hIcon)
    $g.Dispose()
    return $icon
}

$script:CustomIcon = New-AppIcon

# --- Accurate Portable Directory Resolution (Works identically for .ps1 and moved .exe) ---
$CurrentProcessPath = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
if ($CurrentProcessPath -like "*powershell.exe" -or $CurrentProcessPath -like "*pwsh.exe") {
    $BaseDir = Split-Path -Parent $MyInvocation.MyCommand.Path
} else {
    $BaseDir = [System.AppContext]::BaseDirectory.TrimEnd('\')
}

$RepoUrl        = "https://github.com/Alir34a/SkipVPN"
$BypassFile     = Join-Path $BaseDir "bypass.txt"
$StateFile      = Join-Path $BaseDir "state.json"
$TaskName       = "SkipVPN_AutoStart"
$StartMinimized = ($args -contains "--minimized") -or ($args -contains "-minimized")

if (-not (Test-Path $BypassFile)) {
    Set-Content -Path $BypassFile -Value "# Add one domain per line`ndigikala.com`nwww.digikala.com" -Encoding UTF8
}

$script:DnsCache     = @{}
$script:LastVpnState = $null
$script:LastGateway  = $null
$script:AllowExit    = $false

# --- Startup Task Scheduler Management ---

function Test-StartupEnabled {
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    return ($null -ne $task)
}

function Set-StartupEnabled {
    param([bool]$Enable)
    if ($Enable) {
        if ($CurrentProcessPath -like "*powershell.exe" -or $CurrentProcessPath -like "*pwsh.exe") {
            $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" --minimized"
        } else {
            $exeFull = Join-Path $BaseDir (Split-Path -Leaf $CurrentProcessPath)
            $action = New-ScheduledTaskAction -Execute "`"$exeFull`"" -Argument "--minimized"
        }
        $trigger   = New-ScheduledTaskTrigger -AtLogOn
        $principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Highest
        $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Days 0)
        Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
    } else {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    }
}

# --- Core Networking Functions ---

function Get-PhysicalGateway {
    $adapters = [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()
    $candidates = @()

    foreach ($nic in $adapters) {
        if ($nic.OperationalStatus -ne [System.Net.NetworkInformation.OperationalStatus]::Up) { continue }
        if ($nic.NetworkInterfaceType -eq [System.Net.NetworkInformation.NetworkInterfaceType]::Loopback) { continue }

        $desc = $nic.Description
        $name = $nic.Name
        if ($desc -match 'TAP|TUN|WireGuard|OpenVPN|VPN|Cisco|Fortinet|Juniper|Virtual|Hyper-V|VMware|Loopback|Pseudo|ZeroTier|Tailscale|WARP|Wintun|Nekoray|Sing-box|Clash|v2ray' -or
            $name -match 'VPN|WireGuard|OpenVPN|TUN|TAP|ZeroTier|Tailscale|WARP|Clash|Sing') {
            continue
        }

        $ipProps = $nic.GetIPProperties()
        $gw = $ipProps.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork -and $_.Address.ToString() -ne "0.0.0.0" } | Select-Object -First 1
        if ($gw) {
            $ipv4Props = $ipProps.GetIPv4Properties()
            $candidates += [PSCustomObject]@{
                Gateway        = $gw.Address.ToString()
                InterfaceIndex = $ipv4Props.Index
                InterfaceAlias = $name
            }
        }
    }

    return ($candidates | Select-Object -First 1)
}

function Test-VpnConnected {
    param($PhysInfo)
    if (-not $PhysInfo) { return $false }

    $bestIf = [NativeNet]::GetInterfaceForIP("1.1.1.1")
    if ($bestIf -gt 0 -and $bestIf -ne $PhysInfo.InterfaceIndex) {
        return $true
    }

    $adapters = [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()
    foreach ($nic in $adapters) {
        if ($nic.OperationalStatus -eq [System.Net.NetworkInformation.OperationalStatus]::Up) {
            $ipv4 = $null
            try { $ipv4 = $nic.GetIPProperties().GetIPv4Properties() } catch {}
            if ($ipv4 -and $ipv4.Index -ne $PhysInfo.InterfaceIndex) {
                if ($nic.Description -match 'TAP|TUN|WireGuard|OpenVPN|VPN|Cisco|Fortinet|Juniper|ZeroTier|Tailscale|WARP|Wintun|Nekoray|Sing-box|Clash|v2ray' -or
                    $nic.Name -match 'VPN|WireGuard|OpenVPN|TUN|TAP|ZeroTier|Tailscale|WARP|Clash|Sing') {
                    return $true
                }
            }
        }
    }

    try {
        $proxyEnabled = (Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -Name ProxyEnable -ErrorAction SilentlyContinue).ProxyEnable
        if ($proxyEnabled -eq 1) { return $true }
    } catch {}

    return $false
}

function Get-DomainList {
    if (-not (Test-Path $BypassFile)) { return @() }
    return Get-Content -Path $BypassFile -Encoding UTF8 | ForEach-Object {
        $raw = ($_ -split '#')[0].Trim().ToLower()
        if ($raw -ne "") {
            $clean = $raw -replace '^[a-z]+://', ''
            $clean = ($clean -split '/')[0]
            $clean = ($clean -split ':')[0]
            $clean = $clean.Trim('.')
            if ($clean -match '^[a-z0-9.-]+\.[a-z]{2,}$') {
                $clean
            }
        }
    } | Select-Object -Unique
}

function Get-ActiveState {
    if (-not (Test-Path $StateFile)) { return @() }
    try {
        $data = Get-Content -Path $StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($data) { return @($data) }
    } catch {}
    return @()
}

function Resolve-DomainFast {
    param([string]$Domain, [switch]$ForceRefresh)
    if (-not $ForceRefresh -and $script:DnsCache.ContainsKey($Domain)) {
        return $script:DnsCache[$Domain]
    }
    try {
        $ips = [System.Net.Dns]::GetHostAddresses($Domain) |
               Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork } |
               ForEach-Object { $_.IPAddressToString } |
               Select-Object -Unique
        $script:DnsCache[$Domain] = @($ips)
        return @($ips)
    } catch {
        $script:DnsCache[$Domain] = @()
        return @()
    }
}

function Invoke-ResetRoutes {
    $saved = Get-ActiveState
    if ($saved.Count -gt 0) {
        $uniqueIps = $saved | Select-Object -ExpandProperty IP -Unique
        $cmds = ($uniqueIps | ForEach-Object { "route delete $_" }) -join " & "
        if ($cmds) {
            Start-Process -FilePath "cmd.exe" -ArgumentList "/c $cmds" -WindowStyle Hidden -Wait
        }
    }
    Set-Content -Path $StateFile -Value "[]" -Encoding UTF8
}

function Invoke-ApplyRoutes {
    $phys = Get-PhysicalGateway
    if (-not $phys) { return $false }

    Invoke-ResetRoutes
    $domains = Get-DomainList
    $applied = @()
    $routeCommands = @()

    foreach ($domain in $domains) {
        $ips = Resolve-DomainFast -Domain $domain -ForceRefresh
        foreach ($ip in $ips) {
            $routeCommands += "route delete $ip"
            $routeCommands += "route add $ip mask 255.255.255.255 $($phys.Gateway) metric 1"
            $applied += [PSCustomObject]@{
                Domain  = $domain
                IP      = $ip
                Gateway = $phys.Gateway
            }
        }
    }

    if ($routeCommands.Count -gt 0) {
        $batch = $routeCommands -join " & "
        Start-Process -FilePath "cmd.exe" -ArgumentList "/c $batch" -WindowStyle Hidden -Wait
    }

    if ($applied.Count -gt 0) {
        $applied | ConvertTo-Json -Depth 3 | Set-Content -Path $StateFile -Encoding UTF8
    } else {
        Set-Content -Path $StateFile -Value "[]" -Encoding UTF8
    }
    return $true
}

function Get-VerificationResults {
    param([switch]$ForceDns)
    $phys = Get-PhysicalGateway
    $vpnOn = Test-VpnConnected -PhysInfo $phys
    $domains = Get-DomainList
    $activeState = Get-ActiveState
    $activeIps = @($activeState | Select-Object -ExpandProperty IP -Unique)
    $results = @()

    foreach ($domain in $domains) {
        $ips = Resolve-DomainFast -Domain $domain -ForceRefresh:$ForceDns
        if ($ips.Count -eq 0) {
            $results += [PSCustomObject]@{
                Domain  = $domain
                IP      = "-"
                Status  = "DNS ERROR"
                Gateway = "-"
            }
            continue
        }

        foreach ($ip in $ips) {
            $bestIf = [NativeNet]::GetInterfaceForIP($ip)
            $isPhysicalRoute = ($phys -and ($bestIf -eq $phys.InterfaceIndex))

            if (($activeIps -contains $ip) -and $isPhysicalRoute) {
                $status  = "BYPASS (Active)"
                $gateway = $phys.Gateway
            } elseif ($vpnOn -and -not $isPhysicalRoute) {
                $status  = "Via VPN"
                $gateway = "VPN Tunnel"
            } elseif ($vpnOn) {
                $status  = "Via VPN (Proxy)"
                $gateway = "System Proxy"
            } else {
                $status  = "Direct (VPN Off)"
                $gateway = if ($phys) { $phys.Gateway } else { "-" }
            }

            $results += [PSCustomObject]@{
                Domain  = $domain
                IP      = $ip
                Status  = $status
                Gateway = $gateway
            }
        }
    }
    return @($results)
}

# --- Initialize WPF Application ---

$App = [System.Windows.Application]::Current
if (-not $App) {
    $App = New-Object System.Windows.Application
}
$App.ShutdownMode = [System.Windows.ShutdownMode]::OnExplicitShutdown

[xml]$Xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="SkipVPN — Open Specific Websites Without VPN" Height="580" Width="800"
        WindowStartupLocation="CenterScreen" Background="#1E1E2E" Foreground="#CDD6F4"
        FontFamily="Segoe UI">
    <Grid Margin="16">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Header & Status Cards -->
        <Border Grid.Row="0" Background="#181825" CornerRadius="8" Padding="14" Margin="0,0,0,12" BorderBrush="#313244" BorderThickness="1">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                    <TextBlock Text="PHYSICAL GATEWAY" FontSize="11" Foreground="#A6ADC8" FontWeight="SemiBold"/>
                    <TextBlock x:Name="TxtGateway" Text="Detecting..." FontSize="15" FontWeight="Bold" Foreground="#89B4FA" Margin="0,4,0,0"/>
                </StackPanel>
                <StackPanel Grid.Column="1">
                    <TextBlock Text="VPN STATUS" FontSize="11" Foreground="#A6ADC8" FontWeight="SemiBold"/>
                    <TextBlock x:Name="TxtVpnStatus" Text="Checking..." FontSize="15" FontWeight="Bold" Foreground="#F9E2AF" Margin="0,4,0,0"/>
                </StackPanel>
                <StackPanel Grid.Column="2">
                    <TextBlock Text="SKIPPED IPS (ACTIVE)" FontSize="11" Foreground="#A6ADC8" FontWeight="SemiBold"/>
                    <TextBlock x:Name="TxtRuleCount" Text="0 IPs" FontSize="15" FontWeight="Bold" Foreground="#A6E3A1" Margin="0,4,0,0"/>
                </StackPanel>
            </Grid>
        </Border>

        <!-- Action Controls -->
        <Grid Grid.Row="1" Margin="0,0,0,12">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <Button x:Name="BtnApply" Grid.Column="0" Content="Apply Skip Rules" Padding="14,8" Margin="0,0,8,0"
                    Background="#A6E3A1" Foreground="#11111B" FontWeight="Bold" BorderThickness="0" Cursor="Hand"/>
            <Button x:Name="BtnReset" Grid.Column="1" Content="Reset Rules" Padding="14,8" Margin="0,0,8,0"
                    Background="#F38BA8" Foreground="#11111B" FontWeight="Bold" BorderThickness="0" Cursor="Hand"/>
            <Button x:Name="BtnCheck" Grid.Column="2" Content="Refresh &amp; Check" Padding="14,8"
                    Background="#89B4FA" Foreground="#11111B" FontWeight="Bold" BorderThickness="0" Cursor="Hand"/>

            <StackPanel Grid.Column="3" Orientation="Vertical" HorizontalAlignment="Right" VerticalAlignment="Center">
                <CheckBox x:Name="ChkAutoSync" Content="Auto-Apply on VPN Connect / Auto-Reset on Disconnect"
                          IsChecked="True" Foreground="#CDD6F4" FontSize="12" Margin="0,0,0,4"/>
                <CheckBox x:Name="ChkStartup" Content="Start with Windows (Minimized to System Tray)"
                          IsChecked="False" Foreground="#A6ADC8" FontSize="12"/>
            </StackPanel>
        </Grid>

        <!-- Split View: Domain Editor + Live Route Check -->
        <Grid Grid.Row="2">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="240"/>
                <ColumnDefinition Width="12"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <!-- Left: Domain List Editor -->
            <Border Grid.Column="0" Background="#181825" CornerRadius="8" Padding="10" BorderBrush="#313244" BorderThickness="1">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
                    <TextBlock Grid.Row="0" Text="Skip VPN Domains (bypass.txt)" FontWeight="SemiBold" Margin="0,0,0,8" Foreground="#CDD6F4"/>
                    <TextBox x:Name="TxtDomains" Grid.Row="1" AcceptsReturn="True" VerticalScrollBarVisibility="Auto"
                             Background="#11111B" Foreground="#CDD6F4" BorderBrush="#313244" Padding="6" FontFamily="Consolas" FontSize="12"/>
                    <Button x:Name="BtnSaveDomains" Grid.Row="2" Content="Save List" Margin="0,8,0,0" Padding="8,6"
                            Background="#313244" Foreground="#CDD6F4" BorderThickness="0" Cursor="Hand"/>
                </Grid>
            </Border>

            <!-- Right: Route Status Table -->
            <Border Grid.Column="2" Background="#181825" CornerRadius="8" Padding="10" BorderBrush="#313244" BorderThickness="1">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <TextBlock Grid.Row="0" Text="Live Routing Verification" FontWeight="SemiBold" Margin="0,0,0,8" Foreground="#CDD6F4"/>
                    <DataGrid x:Name="GridStatus" Grid.Row="1" AutoGenerateColumns="False" IsReadOnly="True"
                              Background="#11111B" Foreground="#CDD6F4" RowBackground="#181825" AlternatingRowBackground="#1E1E2E"
                              GridLinesVisibility="Horizontal" HorizontalGridLinesBrush="#313244" BorderThickness="0"
                              HeadersVisibility="Column" FontFamily="Consolas" FontSize="12">
                        <DataGrid.ColumnHeaderStyle>
                            <Style TargetType="DataGridColumnHeader">
                                <Setter Property="Background" Value="#313244"/>
                                <Setter Property="Foreground" Value="#CDD6F4"/>
                                <Setter Property="Padding" Value="8,6"/>
                                <Setter Property="FontWeight" Value="Bold"/>
                            </Style>
                        </DataGrid.ColumnHeaderStyle>
                        <DataGrid.Columns>
                            <DataGridTextColumn Header="Domain" Binding="{Binding Domain}" Width="155"/>
                            <DataGridTextColumn Header="Resolved IP" Binding="{Binding IP}" Width="120"/>
                            <DataGridTextColumn Header="Route Status" Binding="{Binding Status}" Width="135"/>
                            <DataGridTextColumn Header="Active Gateway" Binding="{Binding Gateway}" Width="*"/>
                        </DataGrid.Columns>
                    </DataGrid>
                </Grid>
            </Border>
        </Grid>

        <!-- Footer Log, GitHub Link & Exit Button -->
        <Grid Grid.Row="3" Margin="0,10,0,0">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <TextBlock x:Name="TxtFooter" Grid.Column="0" Text="Initializing..." VerticalAlignment="Center" FontSize="11" Foreground="#A6ADC8" TextTrimming="CharacterEllipsis"/>
            <Button x:Name="BtnGitHub" Grid.Column="1" Content="GitHub" Padding="10,4" Margin="8,0,8,0"
                    Background="#313244" Foreground="#89B4FA" FontSize="11" FontWeight="SemiBold" BorderThickness="0" Cursor="Hand"
                    ToolTip="https://github.com/Alir34a/SkipVPN"/>
            <Button x:Name="BtnExitApp" Grid.Column="2" Content="Quit &amp; Clean" Padding="10,4"
                    Background="#313244" Foreground="#F38BA8" FontSize="11" FontWeight="SemiBold" BorderThickness="0" Cursor="Hand"/>
        </Grid>
    </Grid>
</Window>
"@

$Reader = New-Object System.Xml.XmlNodeReader $Xaml
$Window = [Windows.Markup.XamlReader]::Load($Reader)

$Window.Icon = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon(
    $script:CustomIcon.Handle,
    [System.Windows.Int32Rect]::Empty,
    [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions()
)

$TxtGateway     = $Window.FindName("TxtGateway")
$TxtVpnStatus   = $Window.FindName("TxtVpnStatus")
$TxtRuleCount   = $Window.FindName("TxtRuleCount")
$BtnApply       = $Window.FindName("BtnApply")
$BtnReset       = $Window.FindName("BtnReset")
$BtnCheck       = $Window.FindName("BtnCheck")
$ChkAutoSync    = $Window.FindName("ChkAutoSync")
$ChkStartup     = $Window.FindName("ChkStartup")
$TxtDomains     = $Window.FindName("TxtDomains")
$BtnSaveDomains = $Window.FindName("BtnSaveDomains")
$GridStatus     = $Window.FindName("GridStatus")
$TxtFooter      = $Window.FindName("TxtFooter")
$BtnGitHub      = $Window.FindName("BtnGitHub")
$BtnExitApp     = $Window.FindName("BtnExitApp")

$TxtDomains.Text = Get-Content -Path $BypassFile -Raw -Encoding UTF8
$ChkStartup.IsChecked = Test-StartupEnabled

# Auto-update startup path if the user moved SkipVPN.exe to a new folder
if ($ChkStartup.IsChecked) {
    try { Set-StartupEnabled -Enable $true } catch {}
}

# --- System Tray Icon Setup ---

$NotifyIcon = New-Object System.Windows.Forms.NotifyIcon
$NotifyIcon.Icon = $script:CustomIcon
$NotifyIcon.Text = "SkipVPN"
$NotifyIcon.Visible = $true

$TrayMenu   = New-Object System.Windows.Forms.ContextMenuStrip
$MenuOpen   = $TrayMenu.Items.Add("Open SkipVPN")
$TrayMenu.Items.Add("-") | Out-Null
$MenuApply  = $TrayMenu.Items.Add("Apply Skip Rules Now")
$MenuReset  = $TrayMenu.Items.Add("Reset Rules")
$TrayMenu.Items.Add("-") | Out-Null
$MenuGitHub = $TrayMenu.Items.Add("GitHub Repository")
$MenuExit   = $TrayMenu.Items.Add("Exit (Clean & Quit)")

$NotifyIcon.ContextMenuStrip = $TrayMenu

function Show-DashboardWindow {
    if (-not $Window.IsVisible) {
        $Window.Show()
    }
    $Window.WindowState = [System.Windows.WindowState]::Normal
    $Window.Activate() | Out-Null
}

function Exit-ApplicationClean {
    $script:AllowExit = $true
    $Timer.Stop()
    if ($ChkAutoSync.IsChecked) {
        Invoke-ResetRoutes
    }
    $NotifyIcon.Visible = $false
    $NotifyIcon.Dispose()
    if ($script:AppMutex) {
        try { $script:AppMutex.ReleaseMutex() } catch {}
        $script:AppMutex.Dispose()
    }
    $Window.Close()
    $App.Shutdown()
}

$NotifyIcon.Add_DoubleClick({ Show-DashboardWindow })
$MenuOpen.Add_Click({ Show-DashboardWindow })
$MenuApply.Add_Click({
    Invoke-ApplyRoutes | Out-Null
    Update-Dashboard -RunCheck
})
$MenuReset.Add_Click({
    Invoke-ResetRoutes
    Update-Dashboard -RunCheck
})
$MenuGitHub.Add_Click({ Start-Process $RepoUrl })
$MenuExit.Add_Click({ Exit-ApplicationClean })

$Window.Add_StateChanged({
    if ($Window.WindowState -eq [System.Windows.WindowState]::Minimized) {
        $Window.Hide()
    }
})

$Window.Add_Closing({
    param($sender, $e)
    if (-not $script:AllowExit) {
        $e.Cancel = $true
        $Window.Hide()
        $NotifyIcon.ShowBalloonTip(1500, "SkipVPN", "Minimized to System Tray. Double-click icon to restore.", [System.Windows.Forms.ToolTipIcon]::Info)
    }
})

# --- Dashboard & Controls Logic ---

function Update-Dashboard {
    param([switch]$RunCheck, [switch]$ForceDns)

    $phys = Get-PhysicalGateway
    $vpnOn = Test-VpnConnected -PhysInfo $phys

    if ($phys) {
        $TxtGateway.Text = "$($phys.Gateway) ($($phys.InterfaceAlias))"
    } else {
        $TxtGateway.Text = "Not Found"
    }

    if ($vpnOn) {
        $TxtVpnStatus.Text = "Connected"
        $TxtVpnStatus.Foreground = "#A6E3A1"
        $NotifyIcon.Text = "SkipVPN — VPN Connected"
    } else {
        $TxtVpnStatus.Text = "Disconnected"
        $TxtVpnStatus.Foreground = "#F9E2AF"
        $NotifyIcon.Text = "SkipVPN — VPN Disconnected"
    }

    $activeCount = (Get-ActiveState).Count
    $TxtRuleCount.Text = "$activeCount IPs"

    if ($RunCheck) {
        $GridStatus.ItemsSource = Get-VerificationResults -ForceDns:$ForceDns
    }
}

function Save-DomainEditor {
    Set-Content -Path $BypassFile -Value $TxtDomains.Text.Trim() -Encoding UTF8
}

$BtnSaveDomains.Add_Click({
    Save-DomainEditor
    $TxtFooter.Text = "Saved to: $BypassFile"
    Update-Dashboard -RunCheck -ForceDns
})

$BtnApply.Add_Click({
    Save-DomainEditor
    $TxtFooter.Text = "Applying skip rules..."
    $ok = Invoke-ApplyRoutes
    Update-Dashboard -RunCheck
    $TxtFooter.Text = if ($ok) { "Skip rules applied ($BaseDir)" } else { "Failed: Physical gateway not detected." }
})

$BtnReset.Add_Click({
    $TxtFooter.Text = "Resetting rules..."
    Invoke-ResetRoutes
    Update-Dashboard -RunCheck
    $TxtFooter.Text = "All custom skip rules removed."
})

$BtnCheck.Add_Click({
    Save-DomainEditor
    $TxtFooter.Text = "Checking live routes..."
    Update-Dashboard -RunCheck -ForceDns
    $TxtFooter.Text = "Active folder: $BaseDir"
})

$ChkStartup.Add_Click({
    try {
        Set-StartupEnabled -Enable ([bool]$ChkStartup.IsChecked)
        $TxtFooter.Text = if ($ChkStartup.IsChecked) { "Startup enabled for: $BaseDir" } else { "Removed from Windows Startup." }
    } catch {
        $TxtFooter.Text = "Could not update Windows Startup task."
    }
})

$BtnGitHub.Add_Click({ Start-Process $RepoUrl })
$BtnExitApp.Add_Click({ Exit-ApplicationClean })

# --- Background Network & IPC Watcher ---

$Timer = New-Object System.Windows.Threading.DispatcherTimer
$Timer.Interval = [TimeSpan]::FromMilliseconds(1200)
$Timer.Add_Tick({
    if ($ShowSignalEvent.WaitOne(0)) {
        Show-DashboardWindow
    }

    $phys = Get-PhysicalGateway
    $vpnOn = Test-VpnConnected -PhysInfo $phys
    $currentGw = if ($phys) { $phys.Gateway } else { $null }

    if (($vpnOn -ne $script:LastVpnState) -or ($currentGw -ne $script:LastGateway)) {
        if ($ChkAutoSync.IsChecked) {
            if ($vpnOn) {
                Invoke-ApplyRoutes | Out-Null
                Update-Dashboard -RunCheck
                $TxtFooter.Text = "VPN connected: Skip rules applied ($BaseDir)"
            } else {
                Invoke-ResetRoutes
                Update-Dashboard -RunCheck
                $TxtFooter.Text = "VPN disconnected: Skip rules cleaned up."
            }
        } else {
            Update-Dashboard -RunCheck
        }
        $script:LastVpnState = $vpnOn
        $script:LastGateway  = $currentGw
    }
})

function Initialize-AppEngine {
    $phys = Get-PhysicalGateway
    $vpnOn = Test-VpnConnected -PhysInfo $phys
    $script:LastVpnState = $vpnOn
    $script:LastGateway  = if ($phys) { $phys.Gateway } else { $null }

    if ($ChkAutoSync.IsChecked -and $vpnOn) {
        Invoke-ApplyRoutes | Out-Null
        $TxtFooter.Text = "VPN active — Folder: $BaseDir"
    } else {
        Invoke-ResetRoutes
        $TxtFooter.Text = "Ready — Folder: $BaseDir"
    }

    Update-Dashboard -RunCheck -ForceDns
    $Timer.Start()
}

if ($StartMinimized) {
    Initialize-AppEngine
} else {
    $Window.Show()
    $Window.Activate() | Out-Null
    Initialize-AppEngine
}

$App.Run() | Out-Null