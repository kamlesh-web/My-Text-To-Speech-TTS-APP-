Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Speech
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes 

# --- Dynamic Paths & Fallbacks ---
$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($scriptDir)) { $scriptDir = $PWD.Path }

$tesseractDllPath = Join-Path $scriptDir "Tesseract.dll"
$tessDataPath = Join-Path $scriptDir "tessdata"

if (Test-Path $tesseractDllPath) {
    Add-Type -Path $tesseractDllPath
} else {
    Write-Warning "Could not find Tesseract.dll. OCR fallback will fail."
}

# --- Global Hotkey Form via C# ---
$csharpCode = @"
using System;
using System.Windows.Forms;
using System.Runtime.InteropServices;

public class HotkeyForm : Form {
    [DllImport("user32.dll")]
    public static extern bool RegisterHotKey(IntPtr hWnd, int id, int fsModifiers, int vlc);
    [DllImport("user32.dll")]
    public static extern bool UnregisterHotKey(IntPtr hWnd, int id);

    public event EventHandler TriggerRead;

    protected override void OnLoad(EventArgs e) {
        base.OnLoad(e);
        RegisterHotKey(this.Handle, 1, 0x0006, 0x52); // Ctrl + Shift + R
    }

    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x0312 && m.WParam.ToInt32() == 1) {
            if (TriggerRead != null) TriggerRead(this, EventArgs.Empty);
        }
        base.WndProc(ref m);
    }

    protected override void OnFormClosed(FormClosedEventArgs e) {
        UnregisterHotKey(this.Handle, 1);
        base.OnFormClosed(e);
    }
}
"@
Add-Type -TypeDefinition $csharpCode -ReferencedAssemblies "System.Windows.Forms"

# --- Speech Engine Setup (Local) ---
$synth = New-Object System.Speech.Synthesis.SpeechSynthesizer
$synth.Rate = 0
$synth.Volume = 100

function Speak-Text($text, $voiceName) {
    if (![string]::IsNullOrWhiteSpace($text)) {
        try {
            $synth.SpeakAsyncCancelAll()
            $synth.SelectVoice($voiceName)
            $synth.SpeakAsync($text) | Out-Null
        } catch {
            Write-Warning "Failed to load voice: $voiceName"
        }
    }
}

# --- Speech Engine Setup (Online API Placeholder) ---
function Speak-OnlineText($text, $voiceName) {
    # WARNING: To use true online natural voices, you must integrate an API (like Azure TTS).
    # 1. Sign up for Azure Cognitive Services (Free Tier gives 500k chars/month).
    # 2. Add your API Key and Region below.
    
    $apiKey = "YOUR_AZURE_API_KEY_HERE"
    $region = "eastus" # e.g., eastus

    if ($apiKey -eq "YOUR_AZURE_API_KEY_HERE") {
        [System.Windows.Forms.MessageBox]::Show("To use online voices, please edit the script and add your Azure TTS API key to the Speak-OnlineText function.", "API Key Missing", 0, [System.Windows.Forms.MessageBoxIcon]::Warning)
        return
    }

    # Example Azure REST Call structure:
    # $url = "https://$region.tts.speech.microsoft.com/cognitiveservices/v1"
    # $headers = @{ "Ocp-Apim-Subscription-Key" = $apiKey; "Content-Type" = "application/ssml+xml"; "X-Microsoft-OutputFormat" = "riff-24khz-16bit-mono-pcm" }
    # $ssml = "<speak version='1.0' xml:lang='en-US'><voice xml:lang='en-US' name='$voiceName'>$text</voice></speak>"
    # $response = Invoke-RestMethod -Uri $url -Method Post -Headers $headers -Body $ssml -OutFile "temp_audio.wav"
    # (New-Object System.Media.SoundPlayer("temp_audio.wav")).Play()
}

# --- Continuous Reading Logic ---
function Read-Continuous {
    $btnRead.Text = "Reading..."
    $btnRead.Enabled = $false
    [System.Windows.Forms.Application]::DoEvents() 

    $text = $null

    try {
        $focused = [System.Windows.Automation.AutomationElement]::FocusedElement
        if ($focused) {
            $tp = $focused.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern)
            $selections = $tp.GetSelection()
            
            if ($selections -and $selections.Count -gt 0) {
                $range = $selections[0]
                $range.MoveEndpointByRange([System.Windows.Automation.Text.TextPatternRangeEndpoint]::End, $tp.DocumentRange, [System.Windows.Automation.Text.TextPatternRangeEndpoint]::End)
                $text = $range.GetText(-1)
            }
        }
    } catch { }

    if ([string]::IsNullOrWhiteSpace($text)) {
        try {
            [System.Windows.Forms.Clipboard]::Clear()
            [System.Windows.Forms.SendKeys]::SendWait("^+{END}") 
            Start-Sleep -Milliseconds 150 
            [System.Windows.Forms.SendKeys]::SendWait("^c") 
            Start-Sleep -Milliseconds 250 
            
            if ([System.Windows.Forms.Clipboard]::ContainsText()) {
                $text = [System.Windows.Forms.Clipboard]::GetText()
            }
            [System.Windows.Forms.SendKeys]::SendWait("{RIGHT}")
        } catch { }
    }

    if (![string]::IsNullOrWhiteSpace($text)) {
        $selectedVoice = $comboVoices.SelectedItem.ToString()
        if ($rbLocal.Checked) {
            Speak-Text -text $text -voiceName $selectedVoice
        } else {
            Speak-OnlineText -text $text -voiceName $selectedVoice
        }
    } else {
        Speak-Text "Could not detect text." "Microsoft David Desktop"
    }

    $btnRead.Text = "Read From Here"
    $btnRead.Enabled = $true
}

# --- Speech Control Functions ---
function Pause-Reading { if ($synth.State -eq 'Speaking') { $synth.Pause() } }
function Resume-Reading { if ($synth.State -eq 'Paused') { $synth.Resume() } }
function Stop-Reading { $synth.SpeakAsyncCancelAll() }

# --- GUI Setup ---
$form = New-Object HotkeyForm
$form.Text = "Continuous Reader (Ctrl+Shift+R)"
$form.Size = New-Object System.Drawing.Size(400, 260)
$form.StartPosition = "CenterScreen"
$form.TopMost = $true 
$form.add_TriggerRead({ Read-Continuous })

# Voice Type Toggle
$rbLocal = New-Object System.Windows.Forms.RadioButton
$rbLocal.Text = "Local SAPI5 Voices"
$rbLocal.Location = New-Object System.Drawing.Point(30, 20)
$rbLocal.Size = New-Object System.Drawing.Size(150, 20)
$rbLocal.Checked = $true

$rbOnline = New-Object System.Windows.Forms.RadioButton
$rbOnline.Text = "Online Natural Voices"
$rbOnline.Location = New-Object System.Drawing.Point(200, 20)
$rbOnline.Size = New-Object System.Drawing.Size(150, 20)

# Voice Selection Dropdown
$lblVoice = New-Object System.Windows.Forms.Label
$lblVoice.Text = "Voice:"
$lblVoice.Location = New-Object System.Drawing.Point(30, 50)
$lblVoice.Size = New-Object System.Drawing.Size(40, 20)

$comboVoices = New-Object System.Windows.Forms.ComboBox
$comboVoices.Location = New-Object System.Drawing.Point(80, 47)
$comboVoices.Size = New-Object System.Drawing.Size(270, 20)
$comboVoices.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList

# Function to update dropdown list based on RadioButton
function Update-VoiceList {
    $comboVoices.Items.Clear()
    if ($rbLocal.Checked) {
        $localVoices = $synth.GetInstalledVoices() | Where-Object { $_.Enabled } | ForEach-Object { $_.VoiceInfo.Name }
        if ($localVoices) { 
            $comboVoices.Items.AddRange($localVoices) 
            $comboVoices.SelectedIndex = 0
        }
    } else {
        # Sample Azure Neural Voices
        $onlineVoices = @("en-US-AriaNeural", "en-US-GuyNeural", "en-US-JennyNeural", "en-GB-SoniaNeural")
        $comboVoices.Items.AddRange($onlineVoices)
        $comboVoices.SelectedIndex = 0
    }
}
$rbLocal.Add_CheckedChanged({ Update-VoiceList })
$rbOnline.Add_CheckedChanged({ Update-VoiceList })
Update-VoiceList # Initial load

# Buttons
$btnRead = New-Object System.Windows.Forms.Button
$btnRead.Text = "Read From Here"
$btnRead.Location = New-Object System.Drawing.Point(30, 90)
$btnRead.Size = New-Object System.Drawing.Size(120, 40)
$btnRead.Add_Click({ 
    $form.WindowState = [System.Windows.Forms.FormWindowState]::Minimized
    Speak-Text "Click where to start." $comboVoices.SelectedItem
    Start-Sleep -Seconds 3 
    Read-Continuous
    $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
})

$btnPause = New-Object System.Windows.Forms.Button
$btnPause.Text = "Pause"
$btnPause.Location = New-Object System.Drawing.Point(160, 90)
$btnPause.Size = New-Object System.Drawing.Size(80, 40)
$btnPause.Add_Click({ Pause-Reading })

$btnResume = New-Object System.Windows.Forms.Button
$btnResume.Text = "Resume"
$btnResume.Location = New-Object System.Drawing.Point(250, 90)
$btnResume.Size = New-Object System.Drawing.Size(80, 40)
$btnResume.Add_Click({ Resume-Reading })

$btnStop = New-Object System.Windows.Forms.Button
$btnStop.Text = "Stop"
$btnStop.Location = New-Object System.Drawing.Point(30, 140)
$btnStop.Size = New-Object System.Drawing.Size(80, 40)
$btnStop.Add_Click({ Stop-Reading })

$infoLabel = New-Object System.Windows.Forms.Label
$infoLabel.Text = "Pro Tip: Highlight a starting word and press Ctrl+Shift+R"
$infoLabel.Location = New-Object System.Drawing.Point(30, 190)
$infoLabel.Size = New-Object System.Drawing.Size(320, 20)

$form.Controls.AddRange(@($rbLocal, $rbOnline, $lblVoice, $comboVoices, $btnRead, $btnPause, $btnResume, $btnStop, $infoLabel))
[void]$form.ShowDialog()