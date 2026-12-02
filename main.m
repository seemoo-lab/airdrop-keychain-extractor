//
//  main.m
//
//  Created by Milan Stute on 01.12.20.
//  Copyright © 2020 SEEMOO. All rights reserved.
//

#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import "Sharing/SFAppleIDAccount.h"

static void set_query_value(NSMutableDictionary *query, id key, id value) {
    if (value != nil) {
        [query setObject:value forKey:key];
    }
}

void export_key(SFAppleIDAccount *account, NSString *path) {
    NSData *persistentRef = account.identity.privateKeyPersistentReference;
    if (persistentRef == nil) {
        NSLog(@"Missing persistent reference for private key");
        return;
    }

    NSMutableDictionary *query = [NSMutableDictionary dictionary];
    set_query_value(query, (id)kSecClass, (id)kSecClassKey);
    set_query_value(query, (id)kSecReturnRef, (id)kCFBooleanTrue);
    set_query_value(query, (id)kSecValuePersistentRef, persistentRef);
    CFTypeRef item;
    OSStatus res = SecItemCopyMatching((CFDictionaryRef)query, &item);
    if (res != 0) {
        NSLog(@"Failed to extract key: %@", SecCopyErrorMessageString(res, NULL));
    } else {
        CFDataRef data;
        SecItemImportExportKeyParameters params;
        memset(&params, 0, sizeof(params));
        params.version = SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION;
        params.flags = kSecKeySecurePassphrase;
        params.alertPrompt = (__bridge CFStringRef)@"Enter passphrase for private key";
        NSLog(@"Found key: %@", item);
        res = SecItemExport(item, kSecFormatWrappedOpenSSL, 0, &params, &data);
        if (res != 0) {
            NSLog(@"Failed to export key: %@", SecCopyErrorMessageString(res, NULL));
        } else {
            NSData *d = (__bridge NSData *)(data);
            if ([d writeToFile:path atomically:FALSE]) {
                NSLog(@"Exported key to '%@'", path);
            } else {
                NSLog(@"Failed to write key to '%@'", path);
            }
        }
    }
}

NSData *get_certificate_data(NSData *persistentRef) {
    if (persistentRef == nil) {
        NSLog(@"Missing persistent reference for certificate");
        return NULL;
    }

    NSMutableDictionary *query = [NSMutableDictionary dictionary];
    set_query_value(query, (id)kSecClass, (id)kSecClassCertificate);
    set_query_value(query, (id)kSecReturnRef, (id)kCFBooleanTrue);
    set_query_value(query, (id)kSecValuePersistentRef, persistentRef);

    CFTypeRef item;
    OSStatus res = SecItemCopyMatching((CFDictionaryRef)query, &item);
    if (res != 0) {
        NSLog(@"Failed to extract certificate: %@", SecCopyErrorMessageString(res, NULL));
    } else {
        NSLog(@"Found certificate: %@", item);
        CFDataRef data;
        res = SecItemExport(item, kSecFormatPEMSequence, kSecItemPemArmour, NULL, &data);
        if (res != 0) {
            NSLog(@"Failed to export certificate: %@", SecCopyErrorMessageString(res, NULL));
        } else {
            return (__bridge NSData *)(data);
        }
    }
    return NULL;
}

void export_certificates(const SFAppleIDAccount *account, NSString *path) {
    NSData *intermediate_cert = get_certificate_data(account.identity.intermediateCertificatePersistentReference);
    
    NSData *cert = get_certificate_data(account.identity.certificatePersistentReference);
    
    if (intermediate_cert == NULL || cert == NULL) {
        NSLog(@"Failed to export certificates");
        return;
    }
    NSMutableData *certs = [NSMutableData dataWithLength:0];
    [certs appendData:cert];
    [certs appendData:intermediate_cert];

    if ([certs writeToFile:path atomically:FALSE]) {
        NSLog(@"Exported certificates to '%@'", path);
    } else {
        NSLog(@"Failed to write certificates to '%@'", path);
    }
}

void export_validation_record(const SFAppleIDAccount *account, NSString *path) {
    NSData *data = account.validationRecord.data;
    if (data == nil) {
        NSLog(@"Missing validation record data");
        return;
    }

    if ([data writeToFile:path atomically:FALSE]) {
        NSLog(@"Exported validation record data to '%@'", path);
    } else {
        NSLog(@"Failed to write validation record data to '%@'", path);
    }
}

static SFAppleIDAccount *unarchive_account(NSData *data, NSString *source) {
    if (![data isKindOfClass:NSData.class]) {
        NSLog(@"No account data found in %@", source);
        return nil;
    }

    NSError *error = nil;
    SFAppleIDAccount *account = [NSKeyedUnarchiver unarchivedObjectOfClass:SFAppleIDAccount.class
                                                                  fromData:data
                                                                     error:&error];
    if (account == nil) {
        NSLog(@"Failed to unarchive account from %@: %@", source, error.localizedDescription);
        return nil;
    }

    NSLog(@"Loaded account from %@", source);
    return account;
}

SFAppleIDAccount *load_account(void) {
    // macOS 15 keeps the SFAppleIDAccount archive in sharingd's group container
    NSString *path = [@"~/Library/Group Containers/group.com.apple.sharingd/Library/Application Support/AppleIDAccountInfo.plist"
                      stringByExpandingTildeInPath];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:path];
    if (info == nil) {
        NSLog(@"Could not read '%@'", path);
    }

    SFAppleIDAccount *account = unarchive_account([info objectForKey:@"account"], path);
    if (account != nil) {
        return account;
    }

    // fallback: as defined in sharingd`-[SDAppleIDDatabaseManager _readPrefs]
    NSData *plist = (__bridge NSData *) CFPreferencesCopyValue((CFStringRef)@"AppleIDAccount",
                                                               (CFStringRef)@"com.apple.sharingd",
                                                               (CFStringRef)kCFPreferencesCurrentUser,
                                                               (CFStringRef)kCFPreferencesCurrentHost);

    return unarchive_account(plist, @"com.apple.sharingd AppleIDAccount preference");
}

int main(int argc, const char * argv[]) {

    SFAppleIDAccount *account = load_account();
    if (account == nil) {
        NSLog(@"Could not load Apple ID account, cannot export AirDrop secrets");
        return 1;
    }
    
    // private key and certificate are stored in iCloud keychain
    // persistent reference seems to consist of SQLite table and 'rowid'
    //
    // example (privateKeyPersistentReference):
    // <63657274 00000000 00000002>
    //   c e r t                 ^
    //                         rowid
    
    export_validation_record(account, @"validation_record.cms");
    
    export_certificates(account, @"certificate.pem");

    export_key(account, @"key.pem");
    
    return 0;
}
