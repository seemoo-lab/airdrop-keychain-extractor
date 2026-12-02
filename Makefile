TARGET = airdrop-secret-extractor
ENTITLEMENTS = entitlements.plist
SIGN_IDENTITY = -

all: sign

sign: $(TARGET) $(ENTITLEMENTS)
	codesign -f -s $(SIGN_IDENTITY) --entitlements $(ENTITLEMENTS) $(TARGET)
	@$(MAKE) --no-print-directory verify

verify: $(TARGET)
	codesign -d --entitlements :- $(TARGET) 2>&1

$(TARGET): main.m
	gcc -framework Foundation -framework Security -iframework /System/Library/PrivateFrameworks/ -framework Sharing -o $(TARGET) main.m

clean:
	rm -f $(TARGET)

.PHONY: all sign verify clean
