pub fn build_capture_command(
    profile: AiExecutionProfile,
    marker_id: &str,
    command: &str,
) -> Option<String> {
    match profile {
        AiExecutionProfile::Posix => Some(build_posix_capture_command(marker_id, command)),
        AiExecutionProfile::Powershell => {
            Some(build_powershell_capture_command(marker_id, command))
        }
        AiExecutionProfile::Cmd => Some(build_cmd_capture_command(marker_id, command)),
        AiExecutionProfile::Auto | AiExecutionProfile::SendOnly | AiExecutionProfile::Disabled => {
            None
        }
    }
}

fn build_posix_capture_command(marker_id: &str, command: &str) -> String {
    format!(
        " printf '\\n{MARKER_PREFIX}''START_{marker_id}__\\n'; {{ {command}; }}; _dfec=$?; printf '\\n{MARKER_PREFIX}''END_{marker_id}_'\"$_dfec\"'__\\n'; unset _dfec\n",
    )
}

fn build_powershell_capture_command(marker_id: &str, command: &str) -> String {
    let encoded_command = general_purpose::STANDARD.encode(command.as_bytes());
    format!(
        concat!(
            "$quickiEc = 0; ",
            "$quickiSuccess = $true; ",
            "$quickiLastExit = 0; ",
            "$global:LASTEXITCODE = 0; ",
            "Write-Output (\"`n{MARKER_PREFIX}\" + \"START_{marker_id}__\"); ",
            "try {{ ",
            "$quickiScript = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(\"{encoded_command}\")); ",
            "$quickiScript = $quickiScript + \"`r`n`$quickiSuccess = `$?; `$quickiLastExit = `$LASTEXITCODE\"; ",
            ". ([scriptblock]::Create($quickiScript)); ",
            "if (($quickiLastExit -is [int]) -and $quickiLastExit -ne 0) {{ $quickiEc = $quickiLastExit }} ",
            "elseif ($quickiSuccess) {{ $quickiEc = 0 }} else {{ $quickiEc = 1 ",
            "}} ",
            "}} catch {{ Write-Error $_; $quickiEc = 1 }}; ",
            "Write-Output (\"`n{MARKER_PREFIX}\" + \"END_{marker_id}_\" + $quickiEc + \"__\"); ",
            "Remove-Variable quickiEc,quickiSuccess,quickiLastExit,quickiScript -ErrorAction SilentlyContinue\r\n",
        ),
        MARKER_PREFIX = MARKER_PREFIX,
        marker_id = marker_id,
        encoded_command = encoded_command,
    )
}

fn build_cmd_capture_command(marker_id: &str, command: &str) -> String {
    let command = command
        .replace("\r\n", " & ")
        .replace('\n', " & ")
        .replace('\r', " & ");
    let command = command.trim();
    let command_segment = if command.is_empty() {
        String::new()
    } else {
        format!(" & {command}")
    };

    format!(
        concat!(
            "echo {MARKER_PREFIX}^START_{marker_id}__",
            "{command_segment}",
            " & call echo {MARKER_PREFIX}^END_{marker_id}_^%ERRORLEVEL^%__\r\n",
        ),
        MARKER_PREFIX = MARKER_PREFIX,
        marker_id = marker_id,
        command_segment = command_segment,
    )
}

