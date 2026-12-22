# Bonsai vault compared with the FROST vault

2026-12-22. On-chain privacy is left out: FROST wins it outright. Measurements are ours unless a
source is linked; the FROST side is Zafe 0.1.31.

## Better with Bonsai

| | FROST vault | Bonsai vault |
|---|---|---|
| Future of the money | Upstream: funds left in FROST when Ironwood is frozen or upgraded "would be lost forever" ([pqzcash#49](https://github.com/zcash/pqzcash/issues/49)) | Built for that change |
| Approving | Phones exchange one-time numbers; reusing one leaks the key | One signature, nothing to track |
| Copying or restoring a key | Dangerous: an old copy can reuse a number | Safe |
| Setup | Several rounds, everyone takes part | Each person sends one public key |
| Backup | An encrypted file per person | 24 words; the key list is on chain after the first payment |
| A key on paper | Not possible | Yes |
| Wait enforced by the chain | Not possible: a transaction with no transparent input ignores its lock time (ZIP 248) | Yes |
| Removing someone | Their old share still works with enough other old shares | Their key is useless once the money has moved |
| Balance | Scans the chain | One lookup, but the server learns the address |
| Other wallets | frost-zec, through a test tool | ZIP 48, a draft others are building |

## Worse with Bonsai

| | FROST vault | Bonsai vault |
|---|---|---|
| Replacing a person or a lost key | Same address, money stays put | New address, money moves, payers must be told |
| Losing a key and its backup | The others can rebuild it | Gone; the others must move the money |
| Fee, 2 of 3, one coin | 2,000 zat | 20,000 zat |
| Growth | Same size for any number of signers; more coins add a little | Every coin needs a signature from every signer; about 20 coins per payment at 2 signers |
| Who can pay in | Any wallet that pays shielded addresses | Only wallets with NU8 post-quantum addresses |
| Notes on incoming payments | Yes, a private memo | No |
| Review | FROST is RFC 9591 and years old | Bonsai is weeks old on mainnet and its audit is pending |

## The same

- Any k holders can take the money.
- Limits and checks are rules in the app. Only the Bonsai wait has the chain behind it.
- An approval can't be taken back once it has been sent.
- Neither Zafe version has had an external audit.

## Reading it

Bonsai isn't better at everything: FROST handles people changing far more gracefully. But the first
row decides. A vault for savings can't rest on a scheme whose money may be frozen, so the FROST
advantages only matter again once Zcash has a shielded post-quantum multisig.
