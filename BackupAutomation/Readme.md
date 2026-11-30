# DualNode Backup & Recovery Manager

A terminal-based Linux backup, scheduling, and disaster recovery utility built in Bash. Designed to back up a target folder locally and transfer it to a second Linux machine over the network via IP address, automatically overwriting previous backups and supporting recovery if the primary system experiences data loss or corruption.

## Features

1. **Overwrite Previous Backup:** Maintains a single `latest_backup.tar.gz` archive instead of piling up duplicate timestamped files.
2. **Two-Machine Backup:** Compresses data on the primary laptop (Machine 1) and pushes a copy to a second Linux machine (Machine 2) over SSH (`scp`).
3. **Disaster Recovery:** Pulls `latest_backup.tar.gz` from the second machine (with fallback to the local backup) and extracts files into `recovered_data/`.
4. **User-Input Automation:** Configures `cron` jobs (`--auto` flag) using menu presets or a custom cron expression.
5. **Configurable Remote IP & Folder:** Lets the user set the second machine's username, IP address, and destination path, plus set up passwordless SSH key login.

## Project Structure

```text
BackupAutomation/
├── backup_manager.sh   # Main interactive & automated script
├── README.md           # Project documentation
├── test_data/          # Sample folder to back up
├── backups/            # Local backup archive (generated on run)
├── recovered_data/     # Extracted recovery files (generated on restore)
├── config.env          # Saved settings (excluded via .gitignore)
└── backup.log          # Activity log (excluded via .gitignore)