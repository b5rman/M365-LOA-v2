# Which usage report columns a stored real run proves to be live names (register item 68).
# Each figure is the number of stored report exports, of the Runs read, in which a value that only this report column feeds
# shows in the export. PairedWith: the export cell is fed by two columns together, so the pair is proven, not each one.
# Made from the exports in the owner's output folder by a script that reads counts only. No account and no cell value is in this file.
# LiveCheck: one run of tools/Invoke-ReportColumnCheck.ps1 on a live tenant (the owner's own, by the owner). A PASS means every key and
# every Required column of the column rules was in the header Microsoft served that day, which is the direct proof of a name the
# stored runs prove only as one of a pair. MissingWatch: documented columns the live header did not hold.
# Path is what the tool said that day; the tool did not yet tell a retry of single reports apart from a plain parallel download.
@{
    LiveCheck = @{
        Verdict      = 'PASS'
        Date         = '2027-01-01'
        Path         = 'parallel'
        Reports      = 11
        MissingWatch = @('teamsDeviceUsage|Used Chrome OS')
        # The key and the Required columns of the column rules on the day of the run: what this PASS proves, and nothing made Required since.
        Covered      = @(
            'activeUserDetail|User Principal Name'
            'activeUserDetail|Exchange Last Activity Date'
            'activeUserDetail|Teams Last Activity Date'
            'activeUserDetail|OneDrive Last Activity Date'
            'activeUserDetail|SharePoint Last Activity Date'
            'm365AppDetail|User Principal Name'
            'm365AppDetail|Outlook (Windows)'
            'm365AppDetail|Word (Windows)'
            'm365AppDetail|Excel (Windows)'
            'm365AppDetail|PowerPoint (Windows)'
            'm365AppDetail|OneNote (Windows)'
            'm365AppDetail|Outlook (Mac)'
            'm365AppDetail|Word (Mac)'
            'm365AppDetail|Excel (Mac)'
            'm365AppDetail|PowerPoint (Mac)'
            'm365AppDetail|OneNote (Mac)'
            'm365AppDetail|Outlook (Mobile)'
            'm365AppDetail|Word (Mobile)'
            'm365AppDetail|Excel (Mobile)'
            'm365AppDetail|PowerPoint (Mobile)'
            'm365AppDetail|OneNote (Mobile)'
            'm365AppDetail|Outlook (Web)'
            'm365AppDetail|Word (Web)'
            'm365AppDetail|Excel (Web)'
            'm365AppDetail|PowerPoint (Web)'
            'm365AppDetail|OneNote (Web)'
            'emailActivity|User Principal Name'
            'emailActivity|Send Count'
            'emailActivity|Receive Count'
            'emailActivity|Read Count'
            'teamsActivity|User Principal Name'
            'teamsActivity|Team Chat Message Count'
            'teamsActivity|Private Chat Message Count'
            'teamsActivity|Call Count'
            'teamsActivity|Meeting Count'
            'oneDriveActivity|User Principal Name'
            'oneDriveActivity|Viewed Or Edited File Count'
            'oneDriveActivity|Synced File Count'
            'oneDriveActivity|Shared Internally File Count'
            'oneDriveActivity|Shared Externally File Count'
            'sharePointActivity|User Principal Name'
            'sharePointActivity|Viewed Or Edited File Count'
            'sharePointActivity|Shared Internally File Count'
            'sharePointActivity|Shared Externally File Count'
            'sharePointActivity|Visited Page Count'
            'mailboxUsage|User Principal Name'
            'mailboxUsage|Storage Used (Byte)'
            'emailAppUsage|User Principal Name'
            'emailAppUsage|Outlook For Windows'
            'emailAppUsage|Outlook For Mac'
            'emailAppUsage|Outlook For Web'
            'emailAppUsage|Outlook For Mobile'
            'emailAppUsage|Other For Mobile'
            'emailAppUsage|IMAP4 App'
            'emailAppUsage|SMTP App'
            'oneDriveUsage|Owner Principal Name'
            'oneDriveUsage|Storage Used (Byte)'
            'teamsDeviceUsage|User Principal Name'
            'teamsDeviceUsage|Used Windows'
            'teamsDeviceUsage|Used Mac'
            'teamsDeviceUsage|Used Web'
            'teamsDeviceUsage|Used iOS'
            'teamsDeviceUsage|Used Android Phone'
            'activations|User Principal Name'
            'activations|Product Type'
            'activations|Windows'
            'activations|Mac'
            'activations|iOS'
            'activations|Android'
        )
    }
    Runs  = 46
    Names = @{
        'activations|Android' = @{ Runs = 40 }
        'activations|Mac' = @{ Runs = 40 }
        'activations|Product Type' = @{ Runs = 46 }
        'activations|Windows' = @{ Runs = 46 }
        'activations|Windows 10 Mobile' = @{ Runs = 0 }
        'activations|iOS' = @{ Runs = 40 }
        'activeUserDetail|Exchange Last Activity Date' = @{ Runs = 46 }
        'activeUserDetail|Has Exchange License' = @{ Runs = 46 }
        'activeUserDetail|Has OneDrive License' = @{ Runs = 46 }
        'activeUserDetail|Has SharePoint License' = @{ Runs = 46 }
        'activeUserDetail|Has Teams License' = @{ Runs = 46 }
        'activeUserDetail|OneDrive Last Activity Date' = @{ Runs = 46 }
        'activeUserDetail|SharePoint Last Activity Date' = @{ Runs = 46 }
        'activeUserDetail|Teams Last Activity Date' = @{ Runs = 46 }
        'emailActivity|Read Count' = @{ Runs = 40 }
        'emailActivity|Receive Count' = @{ Runs = 46 }
        'emailActivity|Send Count' = @{ Runs = 40 }
        'emailAppUsage|IMAP4 App' = @{ Runs = 5 }
        'emailAppUsage|Other For Mobile' = @{ Runs = 40 }
        'emailAppUsage|Outlook For Mac' = @{ Runs = 40 }
        'emailAppUsage|Outlook For Mobile' = @{ Runs = 40 }
        'emailAppUsage|Outlook For Web' = @{ Runs = 40 }
        'emailAppUsage|Outlook For Windows' = @{ Runs = 40 }
        'emailAppUsage|POP3 App' = @{ Runs = 0 }
        'emailAppUsage|SMTP App' = @{ Runs = 5 }
        'm365AppDetail|Excel (Mac)' = @{ Runs = 40; PairedWith = 'm365AppDetail|Excel (Windows)' }
        'm365AppDetail|Excel (Mobile)' = @{ Runs = 40 }
        'm365AppDetail|Excel (Web)' = @{ Runs = 40 }
        'm365AppDetail|Excel (Windows)' = @{ Runs = 40; PairedWith = 'm365AppDetail|Excel (Mac)' }
        'm365AppDetail|OneNote (Mac)' = @{ Runs = 40; PairedWith = 'm365AppDetail|OneNote (Windows)' }
        'm365AppDetail|OneNote (Mobile)' = @{ Runs = 40 }
        'm365AppDetail|OneNote (Web)' = @{ Runs = 40 }
        'm365AppDetail|OneNote (Windows)' = @{ Runs = 40; PairedWith = 'm365AppDetail|OneNote (Mac)' }
        'm365AppDetail|Outlook (Mac)' = @{ Runs = 40; PairedWith = 'm365AppDetail|Outlook (Windows)' }
        'm365AppDetail|Outlook (Mobile)' = @{ Runs = 40 }
        'm365AppDetail|Outlook (Web)' = @{ Runs = 42 }
        'm365AppDetail|Outlook (Windows)' = @{ Runs = 40; PairedWith = 'm365AppDetail|Outlook (Mac)' }
        'm365AppDetail|PowerPoint (Mac)' = @{ Runs = 40; PairedWith = 'm365AppDetail|PowerPoint (Windows)' }
        'm365AppDetail|PowerPoint (Mobile)' = @{ Runs = 35 }
        'm365AppDetail|PowerPoint (Web)' = @{ Runs = 40 }
        'm365AppDetail|PowerPoint (Windows)' = @{ Runs = 40; PairedWith = 'm365AppDetail|PowerPoint (Mac)' }
        'm365AppDetail|Word (Mac)' = @{ Runs = 40; PairedWith = 'm365AppDetail|Word (Windows)' }
        'm365AppDetail|Word (Mobile)' = @{ Runs = 40 }
        'm365AppDetail|Word (Web)' = @{ Runs = 43 }
        'm365AppDetail|Word (Windows)' = @{ Runs = 40; PairedWith = 'm365AppDetail|Word (Mac)' }
        'mailboxUsage|Item Count' = @{ Runs = 46 }
        'mailboxUsage|Storage Used (Byte)' = @{ Runs = 46 }
        'oneDriveActivity|Shared Externally File Count' = @{ Runs = 40; PairedWith = 'oneDriveActivity|Shared Internally File Count' }
        'oneDriveActivity|Shared Internally File Count' = @{ Runs = 40; PairedWith = 'oneDriveActivity|Shared Externally File Count' }
        'oneDriveActivity|Synced File Count' = @{ Runs = 40 }
        'oneDriveActivity|Viewed Or Edited File Count' = @{ Runs = 43 }
        'oneDriveUsage|File Count' = @{ Runs = 46 }
        'oneDriveUsage|Storage Used (Byte)' = @{ Runs = 46 }
        'sharePointActivity|Shared Externally File Count' = @{ Runs = 40; PairedWith = 'sharePointActivity|Shared Internally File Count' }
        'sharePointActivity|Shared Internally File Count' = @{ Runs = 40; PairedWith = 'sharePointActivity|Shared Externally File Count' }
        'sharePointActivity|Viewed Or Edited File Count' = @{ Runs = 43 }
        'sharePointActivity|Visited Page Count' = @{ Runs = 40 }
        'teamsActivity|Call Count' = @{ Runs = 40 }
        'teamsActivity|Meeting Count' = @{ Runs = 40 }
        'teamsActivity|Meetings Organized Count' = @{ Runs = 40 }
        'teamsActivity|Private Chat Message Count' = @{ Runs = 40 }
        'teamsActivity|Team Chat Message Count' = @{ Runs = 35 }
        'teamsDeviceUsage|Used Android Phone' = @{ Runs = 40 }
        'teamsDeviceUsage|Used Chrome OS' = @{ Runs = 40; PairedWith = 'teamsDeviceUsage|Used Web' }
        'teamsDeviceUsage|Used Mac' = @{ Runs = 40 }
        'teamsDeviceUsage|Used Web' = @{ Runs = 40; PairedWith = 'teamsDeviceUsage|Used Chrome OS' }
        'teamsDeviceUsage|Used Windows' = @{ Runs = 40 }
        'teamsDeviceUsage|Used iOS' = @{ Runs = 40 }
    }
}
