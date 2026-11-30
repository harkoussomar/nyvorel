# Nyvorel Backup & Recovery

Save a copy of this guide somewhere you can reach from a different computer. If your backup drive contains `recovery/RESTORE.md`, also keep a copy of that machine-specific guide. Store your Restic repository password separately from the drive and the guide.

## Set up backup

1. Decide which files you need back after a disk failure. Set your backup job to cover those paths and use Timeshift for system rollback points.
2. Connect the drive and confirm its filesystem UUID and mountpoint. If the drive already holds a Restic repository, identify it and confirm that your existing password opens it. Preserve its files and repository.
3. On a fresh Arch installation, install and configure Restic and Timeshift separately, including the appropriate backup and scheduling services for your machine. Nyvorel’s deployment script migrates an existing Backup & Recovery service installation. See `rust/backup-recovery/README.md` in the Nyvorel source tree for that procedure.
4. In **Backup & Recovery**, verify the drive, run **Back up now**, then check the resulting snapshot and the status of **Test restoring one file**. Include one of your own important files in a separate practice restore.

## Recover files

1. Mount the correct drive and make sure you can open the Restic repository with the password you stored. The examples below use `/mnt/backup/restic`. Substitute the path to your repository.
2. List snapshots and choose one from before the loss. Use `restic ls` with its ID to find the path as stored in the snapshot.

   ```sh
   restic --repo /mnt/backup/restic snapshots
   restic --repo /mnt/backup/restic ls SNAPSHOT_ID
   ```

3. Use an empty destination with enough space. Replace `SNAPSHOT_ID:/path/to/parent` with the snapshot ID and the directory that contained the file. Replace `/filename` with the path within that directory. Leave the existing files and folders in place while you inspect the recovered copy.

   ```sh
   restore_dir=$(mktemp -d "$HOME/Nyvorel-recovery.XXXXXXXX") &&
     restic --repo /mnt/backup/restic restore 'SNAPSHOT_ID:/path/to/parent' --target "$restore_dir" --include '/filename' --verify
   ```

4. Open the recovered files and check the contents. Copy them back when you’re ready. If the repository requires administrator access, use the access method from your machine-specific guide and check who owns the restored files before copying them into your home directory.

[Restic restore documentation](https://restic.readthedocs.io/en/stable/050_restore.html)

## Roll back an update

1. Save recent work and identify the Timeshift restore point from before the update. If Arch won’t boot, start a live Linux system that can access the backup drive and run Timeshift.
2. In Timeshift, review the date, affected filesystems, and target disk before starting the rollback. The target needs to be your system volume.
3. Reboot and check the changes you were recovering from. Use Restic for personal files covered by your backup.

[Timeshift documentation](https://github.com/linuxmint/timeshift)

## Rebuild on a new disk

1. Boot your rescue media. Identify the replacement disk and the backup drive by their size and identity before making changes.
2. Open `recovery/RESTORE.md` from the mounted backup drive, or use the copy saved earlier. Use its partition, encryption, boot, and package instructions for this machine.
3. Open the encrypted Restic repository, inspect the selected snapshot and recover a sample file before restoring the required data. Use the recovery manifests to identify packages and machine-specific configuration.
4. When the rebuilt system boots, check files, ownership, network access, and backup scheduling. Verify a new backup and perform a restore test before relying on it again.
