[CmdletBinding()]
param(
    [ValidateSet('Check', 'Inputs', 'Audit', 'Sample', 'Prepare', 'Merge', 'Voices', 'Observers', 'Extended', 'Modules', 'Readback', 'Listen', 'Native', 'Joint', 'Upgrade', 'Sources', 'FullImages', 'Mounted', 'Test', 'Rebuild', 'TransferBase', 'Transfer', 'VerifyTransfer', 'TestTransfer')]
    [string]$Stage = 'Check',
    [ValidateRange(1,6)] [int]$Jobs = 3
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Python = Join-Path $Root '.venv\Scripts\python.exe'
if (-not (Test-Path -LiteralPath $Python -PathType Leaf)) {
    throw "Missing project Python 3.12: $Python"
}

function Invoke-PjdPython {
    & $Python -B -X utf8 @args
    if ($LASTEXITCODE -ne 0) { throw "Python stage failed ($LASTEXITCODE) $args" }
}

function Invoke-PjdLinux {
    & wsl.exe -d Ubuntu -- env PYTHONDONTWRITEBYTECODE=1 @args
    if ($LASTEXITCODE -ne 0) { throw "WSL stage failed ($LASTEXITCODE) $args" }
}

function Invoke-PjdStage([string]$Name) {
    Write-Host "== PJDIOS $Name =="
    switch ($Name) {
        'Check' {
            Invoke-PjdPython -m pjdios.verify_outputs
            Invoke-PjdPython -m pjdios.shader_review
            Invoke-PjdPython -m pjdios.arm_replay
            'Test','Readback','Sources','Native','Joint' | ForEach-Object { Invoke-PjdStage $_ }
        }
        'Inputs' {
            Invoke-PjdPython -m pjdios.nx verify images rewrite shaders
            Invoke-PjdPython -m pjdios.embed
            Invoke-PjdPython -m pjdios.score_hooks --trial-rewrite
            Invoke-PjdPython -m pjdios.shader_probe
        }
        'Audit' {
            Invoke-PjdPython -m pjdios.eden
            Invoke-PjdPython -m pjdios.core_merge
            Invoke-PjdPython -m pjdios.eligibility
            Invoke-PjdPython -m pjdios.songs
            Invoke-PjdPython -m pjdios.lyrics
            Invoke-PjdPython -m pjdios.scene_probe
            Invoke-PjdPython -m pjdios.scene_export
            Invoke-PjdPython -m pjdios.xpack
            Invoke-PjdPython -m pjdios.f2nd
            Invoke-PjdPython -m pjdios.echo_alignment
            Invoke-PjdPython -m pjdios.control_probe
            Invoke-PjdPython -m pjdios.rewind_review
            Invoke-PjdPython -m pjdios.lyric_sources
            Invoke-PjdPython -m pjdios.lyric_gaps
            Invoke-PjdPython -m pjdios.module_probe
            Invoke-PjdPython -m pjdios.module_slots
        }
        'Sample' {
            Invoke-PjdPython -m pjdios.eden_sample
            Invoke-PjdPython -m pjdios.fixed baseline
            Invoke-PjdPython -m pjdios.fixed single
            Invoke-PjdPython -m pjdios.fixed selected
        }
        'Prepare' {
            Invoke-PjdPython -u -m pjdios.batch prepare --jobs $Jobs
        }
        'Merge' {
            Invoke-PjdPython -u -m pjdios.batch build --jobs $Jobs
            Invoke-PjdPython -m pjdios.check_catalog expanded
        }
        'Voices' {
            Invoke-PjdPython -m pjdios.voice_probe --jobs $Jobs
            Invoke-PjdPython -m pjdios.voice_tails
            Invoke-PjdPython -m pjdios.core_audio all
        }
        'Observers' {
            Invoke-PjdPython -m pjdios.lyric_hooks --trial-rewrite
            Invoke-PjdPython -m pjdios.arm_replay
            Invoke-PjdLinux bash tests/lyric_runtime/run.sh
        }
        'Extended' {
            Invoke-PjdPython -u -m pjdios.lab all --jobs $Jobs
            Invoke-PjdPython -m pjdios.core_audio all --integrated
        }
        'Modules' {
            Invoke-PjdPython -u -m pjdios.module_trial all --jobs $Jobs
            Invoke-PjdPython -m pjdios.core_audio all --modules
            Invoke-PjdPython -m pjdios.audio_audit --jobs $Jobs
        }
        'Readback' {
            Invoke-PjdPython -m pjdios.fixed verify
            Invoke-PjdPython -m pjdios.batch verify
            'single','selected','expanded' | ForEach-Object {
                Invoke-PjdPython -m pjdios.check_catalog $_
            }
            Invoke-PjdPython -m pjdios.core_audio verify
            Invoke-PjdPython -m pjdios.lab verify
            Invoke-PjdPython -m pjdios.core_audio verify --integrated
            Invoke-PjdPython -m pjdios.module_trial verify
            Invoke-PjdPython -m pjdios.core_audio verify --modules
            Invoke-PjdPython -m pjdios.report
            if (Get-Command node -ErrorAction SilentlyContinue) {
                & node tests/report.cjs
                if ($LASTEXITCODE -ne 0) { throw 'Report filter tests failed' }
            }
        }
        'Listen' {
            & node tests/listen.cjs
            if ($LASTEXITCODE -ne 0) { throw 'Offline browser fixture failed' }
        }
        'Sources' {
            Invoke-PjdPython -m pjdios.provenance
            Invoke-PjdPython -m pjdios.core_requirements
            Invoke-PjdPython -m pjdios.jacket_check --jobs $Jobs
        }
        'FullImages' {
            Invoke-PjdLinux bash tests/vfs/full.sh
        }
        'Mounted' {
            Invoke-PjdLinux bash tests/hlefs/run.sh
        }
        'Upgrade' {
            Invoke-PjdLinux bash tests/upgrade/run.sh
        }
        'TransferBase' {
            Invoke-PjdPython -u -m pjdios.transfer base
        }
        'Transfer' {
            Invoke-PjdPython -u -m pjdios.transfer current
        }
        'VerifyTransfer' {
            Invoke-PjdPython -u tools/verify_transfer.py --folder private/transfer
        }
        'TestTransfer' {
            Invoke-PjdPython -u -m tools.rehearse_transfer
        }
        'Native' {
            Invoke-PjdLinux SANITIZE=1 bash tests/scores/run.sh
            Invoke-PjdLinux bash tests/extension/run.sh
            Invoke-PjdLinux bash tests/lyric_runtime/run.sh product
            Invoke-PjdLinux bash tests/vfs/run.sh
            Invoke-PjdLinux bash tests/score_catalog/run.sh selected expanded extended modules
        }
        'Test' {
            Invoke-PjdPython -m unittest discover -s tests -v
        }
        'Joint' {
            Invoke-PjdPython -m pjdios.binding
            Invoke-PjdLinux bash tests/binding/run.sh
        }
        'Rebuild' {
            'Inputs','Audit','Sample','Prepare','Merge','Voices','Observers','Extended','Modules','Check' | ForEach-Object { Invoke-PjdStage $_ }
        }
    }
}

Push-Location -LiteralPath $Root
try {
    Invoke-PjdStage $Stage
} finally {
    Pop-Location
}
