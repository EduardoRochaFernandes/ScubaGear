Import-Module (Join-Path -Path $PSScriptRoot -ChildPath '../../../../Modules/Support')

InModuleScope 'Support' {
    Describe "Remove-ScubaModuleVersion" {
        BeforeAll {
            # Use a module name that is genuinely a ScubaGear dependency so the safeguard
            # under test is exercised against the real RequiredVersions.ps1 rather than a stub.
            $RequiredVersionsPath = Join-Path -Path $PSScriptRoot -ChildPath "..\..\..\..\RequiredVersions.ps1"
            if (-not (Test-Path -Path $RequiredVersionsPath -PathType Leaf)) {
                throw "Could not find RequiredVersions.ps1 at expected path: $RequiredVersionsPath"
            }
            . $RequiredVersionsPath
            $script:RequiredModuleName = $ModuleList[0].ModuleName
            $script:RequiredModuleVersion = $ModuleList[0].ModuleVersion
        }

        BeforeEach {
            Mock Write-Warning { }
            Mock Uninstall-Module { }
            Mock Remove-Item { }
        }

        Context "Confirmation support" {
            It "Declares SupportsShouldProcess with a high confirm impact" {
                $CmdletBinding = (Get-Command Remove-ScubaModuleVersion).ScriptBlock.Attributes |
                    Where-Object { $_ -is [System.Management.Automation.CmdletBindingAttribute] }

                $CmdletBinding.SupportsShouldProcess | Should -BeTrue
                $CmdletBinding.ConfirmImpact | Should -Be 'High'
            }

            It "Exposes the -WhatIf and -Confirm parameters" {
                $Parameters = (Get-Command Remove-ScubaModuleVersion).Parameters

                $Parameters.ContainsKey('WhatIf') | Should -BeTrue
                $Parameters.ContainsKey('Confirm') | Should -BeTrue
            }

            It "Removes nothing and reports nothing when -WhatIf is specified" {
                $Outcome = Remove-ScubaModuleVersion -ModuleName $script:RequiredModuleName `
                    -Version $script:RequiredModuleVersion -WhatIf

                $Outcome.Removed | Should -BeFalse
                $Outcome.Warning | Should -BeNullOrEmpty
                Should -Invoke Uninstall-Module -Times 0
                Should -Invoke Remove-Item -Times 0
            }

            It "Does not fall back to deleting the module folder when -WhatIf is specified" {
                # Without the gate, a failing Uninstall-Module would drop through to Remove-Item,
                # so -WhatIf has to stop both paths rather than only the first.
                Mock Uninstall-Module { throw "Module was not installed via PowerShellGet" }

                $Outcome = Remove-ScubaModuleVersion -ModuleName $script:RequiredModuleName `
                    -Version $script:RequiredModuleVersion -WhatIf

                $Outcome.Removed | Should -BeFalse
                Should -Invoke Uninstall-Module -Times 0
                Should -Invoke Remove-Item -Times 0
            }

            It "Uninstalls the requested version when confirmation is suppressed" {
                $Outcome = Remove-ScubaModuleVersion -ModuleName $script:RequiredModuleName `
                    -Version $script:RequiredModuleVersion -Confirm:$false

                $Outcome.Removed | Should -BeTrue
                $Outcome.Warning | Should -BeNullOrEmpty
                Should -Invoke Uninstall-Module -Times 1 -Exactly
            }

            It "Prompts once for a removal that falls back to the file system" {
                Mock Uninstall-Module { throw "Module was not installed via PowerShellGet" }
                Mock Get-Module {
                    @([PSCustomObject]@{
                        Version    = $script:RequiredModuleVersion
                        ModuleBase = 'TestDrive:\FakeModule'
                    })
                }
                Mock Test-Path { $true }

                $Outcome = Remove-ScubaModuleVersion -ModuleName $script:RequiredModuleName `
                    -Version $script:RequiredModuleVersion -Confirm:$false

                $Outcome.Removed | Should -BeTrue
                Should -Invoke Remove-Item -Times 1 -Exactly
            }
        }

        Context "Module name safeguard" {
            It "Rejects a module that is not a ScubaGear dependency" {
                { Remove-ScubaModuleVersion -ModuleName 'NotAScubaGearDependency' -Version '1.0.0' -Confirm:$false } |
                    Should -Throw "*Failed to verify ScubaGear module name: NotAScubaGearDependency*"
            }

            It "Does not remove anything when the module name is rejected" {
                { Remove-ScubaModuleVersion -ModuleName 'NotAScubaGearDependency' -Version '1.0.0' -Confirm:$false } |
                    Should -Throw

                Should -Invoke Uninstall-Module -Times 0
                Should -Invoke Remove-Item -Times 0
            }

            It "Rejects an unknown module before asking the operator to confirm" {
                # The safeguard runs ahead of ShouldProcess, so -WhatIf still surfaces a bad name
                # rather than reporting an operation that would never be allowed.
                { Remove-ScubaModuleVersion -ModuleName 'NotAScubaGearDependency' -Version '1.0.0' -WhatIf } |
                    Should -Throw "*Failed to verify ScubaGear module name*"
            }

            It "Accepts a module named in a prior release's RequiredVersions.ps1" {
                $PriorRelease = Join-Path -Path $TestDrive -ChildPath 'PriorRelease'
                New-Item -Path $PriorRelease -ItemType Directory -Force | Out-Null
                Set-Content -Path (Join-Path -Path $PriorRelease -ChildPath 'RequiredVersions.ps1') -Value @'
$ModuleList = @(
    @{
        ModuleName = 'RetiredScubaDependency'
        ModuleVersion = [version] '1.0.0'
        MaximumVersion = [version] '1.0.0'
    }
)
'@

                $Outcome = Remove-ScubaModuleVersion -ModuleName 'RetiredScubaDependency' `
                    -Version '1.0.0' -RequiredModulesPath $PriorRelease -Confirm:$false

                $Outcome.Removed | Should -BeTrue
                Should -Invoke Uninstall-Module -Times 1 -Exactly
            }

            It "Still rejects a module absent from the supplied prior release list" {
                $PriorRelease = Join-Path -Path $TestDrive -ChildPath 'PriorReleaseReject'
                New-Item -Path $PriorRelease -ItemType Directory -Force | Out-Null
                Set-Content -Path (Join-Path -Path $PriorRelease -ChildPath 'RequiredVersions.ps1') -Value @'
$ModuleList = @(
    @{
        ModuleName = 'RetiredScubaDependency'
        ModuleVersion = [version] '1.0.0'
        MaximumVersion = [version] '1.0.0'
    }
)
'@

                { Remove-ScubaModuleVersion -ModuleName 'SomeOtherModule' -Version '1.0.0' `
                    -RequiredModulesPath $PriorRelease -Confirm:$false } |
                    Should -Throw "*Failed to verify ScubaGear module name: SomeOtherModule*"
            }
        }
    }
}
