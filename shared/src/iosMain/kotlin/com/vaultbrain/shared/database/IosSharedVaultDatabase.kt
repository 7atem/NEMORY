package com.vaultbrain.shared.database

import androidx.room.Room
import androidx.sqlite.driver.bundled.BundledSQLiteDriver
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.coroutines.Dispatchers
import platform.Foundation.NSDocumentDirectory
import platform.Foundation.NSFileManager
import platform.Foundation.NSFileProtectionCompleteUntilFirstUserAuthentication
import platform.Foundation.NSFileProtectionKey
import platform.Foundation.NSURLIsExcludedFromBackupKey
import platform.Foundation.NSUserDomainMask

/**
 * Builds the shared Room database for iOS, stored in the app documents
 * directory with the bundled SQLite driver.
 *
 * Applies `NSURLIsExcludedFromBackupKey` (no iCloud backup) and
 * `NSFileProtectionCompleteUntilFirstUserAuthentication` (hardware-backed
 * encryption while keeping SQLite WAL/SHM files safe across foreground/background
 * transitions) to the database files.
 */
@OptIn(ExperimentalForeignApi::class)
fun getSharedVaultDatabase(): SharedVaultDatabase {
    val fileManager = NSFileManager.defaultManager
    val documentDirectory = fileManager.URLForDirectory(
        directory = NSDocumentDirectory,
        inDomain = NSUserDomainMask,
        appropriateForURL = null,
        create = true,
        error = null,
    ) ?: error("Unable to resolve iOS documents directory")

    // Prevent local vault database from being uploaded to iCloud Backup.
    documentDirectory.setResourceValue(true, forKey = NSURLIsExcludedFromBackupKey, error = null)

    val protectionAttrs = mapOf<Any?, Any?>(
        NSFileProtectionKey to NSFileProtectionCompleteUntilFirstUserAuthentication
    )

    val dbPath = "${documentDirectory.path}/shared_vault.db"
    fun applyProtection() {
        listOf(dbPath, "$dbPath-wal", "$dbPath-shm").forEach { path ->
            if (fileManager.fileExistsAtPath(path)) {
                fileManager.setAttributes(protectionAttrs, ofItemAtPath = path, error = null)
            }
        }
    }
    applyProtection()

    val db = Room.databaseBuilder<SharedVaultDatabase>(
        name = dbPath,
        factory = { SharedVaultDatabaseConstructor.initialize() },
    )
        .setDriver(BundledSQLiteDriver())
        .setQueryCoroutineContext(Dispatchers.Default)
        .fallbackToDestructiveMigration(dropAllTables = true)
        .build()

    applyProtection()
    return db
}
