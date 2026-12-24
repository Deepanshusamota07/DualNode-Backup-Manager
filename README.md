DualNode Backup & Recovery Manager
A terminal-based Linux backup, scheduling, and disaster recovery utility built in Bash. Designed to back up a target folder locally and transfer it to a second Linux machine over the network via IP address, automatically overwriting previous backups and supporting recovery if the primary system experiences data loss or corruption.

Features
Overwrite Previous Backup: Maintains a single latest_backup.tar.gz archive instead of piling up duplicate timestamped files.
Safe Backup Replacement: Creates and verifies a temporary archive before replacing the previous backup on either machine. Failed compression or interrupted transfers leave the previous valid backup in place.
Two-Machine Backup: Compresses data on the primary laptop (Machine 1) and pushes a copy to a second Linux machine (Machine 2) over SSH (scp).
Disaster Recovery: Pulls latest_backup.tar.gz from the second machine (with fallback to the local backup) and extracts files into recovered_data/.
User-Input Automation: Configures cron jobs (--auto flag) using menu presets or a custom cron expression.
Configurable Remote IP & Folder: Lets the user set the second machine's username, IP address, and destination path, plus set up passwordless SSH key login.
Project Structure
BackupAutomation/
├── backup_manager.sh   # Main interactive & automated script
├── README.md           # Project documentation
├── test_data/          # Sample folder to back up
├── backups/            # Local backup archive (generated on run)
├── recovered_data/     # Extracted recovery files (generated on restore)
├── config.env          # Saved settings (excluded via .gitignore)
└── backup.log          # Activity log (excluded via .gitignore)

## Changes — 24 December 2026

- Fixed a reliability bug where a failed backup could overwrite or delete the last working archive.
- Local archives and remote uploads are staged in temporary files, verified with `tar -tzf`, and renamed into place only after verification succeeds.
- Failed local backups stop before uploading; remote failures preserve the previous remote archive. The local copy remains available.
- Scheduled backups now return a nonzero exit status for failures and log the result. Unattended SSH uses batch mode so it does not prompt for credentials.

The normal single-latest-backup design and interactive menu are unchanged.

### Regression tests

From the repository root, run:

```bash
bash tests/backup_reliability.sh
```

The 12 tests use real archive creation, verification and file replacement; SSH/SCP are simulated with local test doubles. They exercise initial backup, failed compression, corrupt archives, interrupted uploads, offline remote, retry, missing source, the interactive menu, first-run failure and local-only backup. A live two-machine SSH test is still recommended before production use.
