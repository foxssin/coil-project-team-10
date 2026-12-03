class_name ProfileOwner
extends RefCounted

# ---------------------------------------------------------------------------
# ProfileOwner: WHO a local progression profile belongs to.
#
# Every profile file records its owner, and every profile lives in its own
# folder derived from that owner (user://profiles/<profile_id>/). A profile
# whose recorded owner differs from the expected owner is never used or
# overwritten; ProfileStore reports it as FOREIGN_OWNER and the service keeps
# it read-only. This is the isolation seam for a future storefront account:
#
#   kind "local"   the one offline profile every build uses today
#                  (profile_id "local", account "")
#   other kinds    reserved. A future platform adapter (for example a Steam
#                  provider) passes its own kind and the numeric account id it
#                  READ from the platform API. This model never queries a
#                  platform and never invents an account id.
#
# Pure model: no autoload identifiers, no file access.
# ---------------------------------------------------------------------------

const KIND_LOCAL := "local"
const LOCAL_PROFILE_ID := "local"
const MAX_ID_LENGTH := 48
const MAX_ACCOUNT_LENGTH := 20

var kind: String = KIND_LOCAL
var account: String = ""
var profile_id: String = LOCAL_PROFILE_ID


static func local_owner() -> ProfileOwner:
	var result := ProfileOwner.new()
	result.kind = KIND_LOCAL
	result.account = ""
	result.profile_id = LOCAL_PROFILE_ID
	return result


static func for_account(owner_kind: String, account_id: String) -> ProfileOwner:
	# Seam for a future platform adapter. The kind is a short lowercase word,
	# the account id must be decimal digits (a platform account number).
	# Returns null for anything else, so a malformed id can never select or
	# create a profile folder outside user://profiles/.
	if owner_kind == KIND_LOCAL or not _is_word(owner_kind, 16):
		return null
	if account_id.is_empty() or account_id.length() > MAX_ACCOUNT_LENGTH or not account_id.is_valid_int():
		return null
	for character in account_id:
		if character < "0" or character > "9":
			return null
	var result := ProfileOwner.new()
	result.kind = owner_kind
	result.account = account_id
	result.profile_id = owner_kind + "_" + account_id
	return result


static func is_valid_profile_id(text: String) -> bool:
	# Lowercase letters first, then letters, digits and underscores. No path
	# separators, dots or drive letters can ever reach a folder name.
	return _is_word(text, MAX_ID_LENGTH, true)


static func _is_word(text: String, max_length: int, allow_digits_and_underscore: bool = false) -> bool:
	if text.is_empty() or text.length() > max_length:
		return false
	for index in range(text.length()):
		var code := text.unicode_at(index)
		var lower := code >= 97 and code <= 122
		var digit := code >= 48 and code <= 57
		if index == 0 and not lower:
			return false
		if lower:
			continue
		if allow_digits_and_underscore and (digit or code == 95):
			continue
		return false
	return true


func is_local() -> bool:
	return kind == KIND_LOCAL


func matches(other_kind: String, other_account: String) -> bool:
	return kind == other_kind and account == other_account


func describe() -> String:
	# Developer text only (never shown to players).
	return "%s/%s" % [kind, profile_id]
