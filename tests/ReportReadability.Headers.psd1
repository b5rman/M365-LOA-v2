# The CSV column headers Microsoft documents for the eleven per-user usage reports the audit downloads (register item 68).
# Copied from the "The CSV file has the following headers for columns" list of each reference page, in the page's order.
# tests/ReportReadability.Tests.ps1 removes each of these columns in turn from a fully active account and compares what the audit
# writes, so a column the audit reads cannot go unclassified in the column rules of modules/GraphCollection.psm1.
# Keys are the report names of Get-GraphReports. Read 2027-01-01.
@{
    activeUserDetail   = @{
        Url     = 'https://learn.microsoft.com/en-us/graph/api/reportroot-getoffice365activeuserdetail?view=graph-rest-1.0'
        Columns = @(
            'Report Refresh Date', 'User Principal Name', 'Display Name', 'Is Deleted', 'Deleted Date', 'Has Exchange License',
            'Has OneDrive License', 'Has SharePoint License', 'Has Skype For Business License', 'Has Yammer License', 'Has Teams License',
            'Exchange Last Activity Date', 'OneDrive Last Activity Date', 'SharePoint Last Activity Date',
            'Skype For Business Last Activity Date', 'Yammer Last Activity Date', 'Teams Last Activity Date', 'Exchange License Assign Date',
            'OneDrive License Assign Date', 'SharePoint License Assign Date', 'Skype For Business License Assign Date',
            'Yammer License Assign Date', 'Teams License Assign Date', 'Assigned Products'
        )
    }
    m365AppDetail      = @{
        Url     = 'https://learn.microsoft.com/en-us/graph/api/reportroot-getm365appuserdetail?view=graph-rest-1.0'
        Columns = @(
            'Report Refresh Date', 'User Principal Name', 'Last Activation Date', 'Last Activity Date', 'Report Period', 'Windows', 'Mac',
            'Mobile', 'Web', 'Outlook', 'Word', 'Excel', 'PowerPoint', 'OneNote', 'Teams', 'Outlook (Windows)', 'Word (Windows)',
            'Excel (Windows)', 'PowerPoint (Windows)', 'OneNote (Windows)', 'Teams (Windows)', 'Outlook (Mac)', 'Word (Mac)', 'Excel (Mac)',
            'PowerPoint (Mac)', 'OneNote (Mac)', 'Teams (Mac)', 'Outlook (Mobile)', 'Word (Mobile)', 'Excel (Mobile)', 'PowerPoint (Mobile)',
            'OneNote (Mobile)', 'Teams (Mobile)', 'Outlook (Web)', 'Word (Web)', 'Excel (Web)', 'PowerPoint (Web)', 'OneNote (Web)', 'Teams (Web)'
        )
    }
    emailActivity      = @{
        Url     = 'https://learn.microsoft.com/en-us/graph/api/reportroot-getemailactivityuserdetail?view=graph-rest-1.0'
        Columns = @(
            'Report Refresh Date', 'User Principal Name', 'Display Name', 'Is Deleted', 'Deleted Date', 'Last Activity Date', 'Send Count',
            'Receive Count', 'Read Count', 'Meeting Created Count', 'Meeting Interacted Count', 'Assigned Products', 'Report Period'
        )
    }
    teamsActivity      = @{
        Url     = 'https://learn.microsoft.com/en-us/graph/api/reportroot-getteamsuseractivityuserdetail?view=graph-rest-1.0'
        Columns = @(
            'Report Refresh Date', 'Tenant Display Name', 'Shared Channel Tenant Display Names', 'User Id', 'User Principal Name',
            'Last Activity Date', 'Is Deleted', 'Deleted Date', 'Assigned Products', 'Team Chat Message Count', 'Private Chat Message Count',
            'Call Count', 'Meeting Count', 'Post Messages', 'Reply Messages', 'Urgent Messages', 'Meetings Organized Count',
            'Meetings Attended Count', 'Ad Hoc Meetings Organized Count', 'Ad Hoc Meetings Attended Count',
            'Scheduled One-time Meetings Organized Count', 'Scheduled One-time Meetings Attended Count',
            'Scheduled Recurring Meetings Organized Count', 'Scheduled Recurring Meetings Attended Count', 'Audio Duration', 'Video Duration',
            'Screen Share Duration', 'Audio Duration In Seconds', 'Video Duration In Seconds', 'Screen Share Duration In Seconds',
            'Has Other Action', 'Is Licensed', 'Report Period'
        )
    }
    oneDriveActivity   = @{
        Url     = 'https://learn.microsoft.com/en-us/graph/api/reportroot-getonedriveactivityuserdetail?view=graph-rest-1.0'
        Columns = @(
            'Report Refresh Date', 'User Principal Name', 'Is Deleted', 'Deleted Date', 'Last Activity Date', 'Viewed Or Edited File Count',
            'Synced File Count', 'Shared Internally File Count', 'Shared Externally File Count', 'Assigned Products', 'Report Period'
        )
    }
    sharePointActivity = @{
        Url     = 'https://learn.microsoft.com/en-us/graph/api/reportroot-getsharepointactivityuserdetail?view=graph-rest-1.0'
        Columns = @(
            'Report Refresh Date', 'User Principal Name', 'Is Deleted', 'Deleted Date', 'Last Activity Date', 'Viewed Or Edited File Count',
            'Synced File Count', 'Shared Internally File Count', 'Shared Externally File Count', 'Visited Page Count', 'Assigned Products',
            'Report Period'
        )
    }
    mailboxUsage       = @{
        Url     = 'https://learn.microsoft.com/en-us/graph/api/reportroot-getmailboxusagedetail?view=graph-rest-1.0'
        # The page's list names "Deleted Item Quota (Byte)" and "Has Archive"; its sample header line lacks both. The list is used.
        Columns = @(
            'Report Refresh Date', 'User Principal Name', 'Display Name', 'Is Deleted', 'Deleted Date', 'Created Date', 'Last Activity Date',
            'Item Count', 'Storage Used (Byte)', 'Issue Warning Quota (Byte)', 'Prohibit Send Quota (Byte)',
            'Prohibit Send/Receive Quota (Byte)', 'Deleted Item Count', 'Deleted Item Size (Byte)', 'Deleted Item Quota (Byte)', 'Has Archive',
            'Report Period'
        )
    }
    emailAppUsage      = @{
        Url     = 'https://learn.microsoft.com/en-us/graph/api/reportroot-getemailappusageuserdetail?view=graph-rest-1.0'
        Columns = @(
            'Report Refresh Date', 'User Principal Name', 'Display Name', 'Is Deleted', 'Deleted Date', 'Last Activity Date', 'Mail For Mac',
            'Outlook For Mac', 'Outlook For Windows', 'Outlook For Mobile', 'Other For Mobile', 'Outlook For Web', 'POP3 App', 'IMAP4 App',
            'SMTP App', 'Report Period'
        )
    }
    oneDriveUsage      = @{
        Url     = 'https://learn.microsoft.com/en-us/graph/api/reportroot-getonedriveusageaccountdetail?view=graph-rest-1.0'
        Columns = @(
            'Report Refresh Date', 'Site URL', 'Owner Display Name', 'Is Deleted', 'Last Activity Date', 'File Count', 'Active File Count',
            'Storage Used (Byte)', 'Storage Allocated (Byte)', 'Owner Principal Name', 'Report Period'
        )
    }
    teamsDeviceUsage   = @{
        Url     = 'https://learn.microsoft.com/en-us/graph/api/reportroot-getteamsdeviceusageuserdetail?view=graph-rest-1.0'
        Columns = @(
            'Report Refresh Date', 'User Id', 'User Principal Name', 'Last Activity Date', 'Is Deleted', 'Deleted Date', 'Used Web',
            'Used Windows Phone', 'Used iOS', 'Used Mac', 'Used Android Phone', 'Used Windows', 'Used Chrome OS', 'Used Linux', 'Is Licensed',
            'Report Period'
        )
    }
    activations        = @{
        Url     = 'https://learn.microsoft.com/en-us/graph/api/reportroot-getoffice365activationsuserdetail?view=graph-rest-1.0'
        Columns = @(
            'Report Refresh Date', 'User Principal Name', 'Display Name', 'Product Type', 'Last Activated Date', 'Windows', 'Mac',
            'Windows 10 Mobile', 'iOS', 'Android', 'Activated On Shared Computer'
        )
    }
}
