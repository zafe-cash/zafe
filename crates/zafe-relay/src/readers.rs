use axum::{body::Bytes, extract::State};
use rusqlite::{params, Connection, OptionalExtension};
use zafe_proto::{
    relay::{
        ReaderGrant, ReaderInfo, ReaderList, ReaderRevoke, ReadersResponse, MAX_READERS_PER_MEMBER,
        READER_IDLE_DAYS,
    },
    IdentityPublic, MailboxId,
};

use super::{
    arr32, mailbox, member, members_of, ok, pending_member, uncount, verified, Gone, Relay,
    RelayError, RelayResult, MAX_READER_TOMBSTONES, PRUNE_BATCH,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Access {
    Member,
    Pending,
    Reader { member: [u8; 32] },
}

impl Access {
    pub(crate) fn keeps_alive(self) -> bool {
        !matches!(self, Access::Reader { .. })
    }
}

pub(crate) struct ReaderRow {
    pub(crate) enc: [u8; 32],
    pub(crate) member: [u8; 32],
    pub(crate) granted_day: i64,
    pub(crate) last_seen_day: i64,
    pub(crate) revoked: bool,
}

pub(crate) fn reader_row(
    db: &Connection,
    id: &MailboxId,
    pk: &[u8; 32],
) -> Result<Option<ReaderRow>, RelayError> {
    let row = db
        .query_row(
            "SELECT reader_enc, member, granted_day, last_seen_day, revoked FROM readers
             WHERE mailbox = ?1 AND reader_sig = ?2",
            params![&id[..], &pk[..]],
            |r| {
                Ok((
                    r.get::<_, Vec<u8>>(0)?,
                    r.get::<_, Vec<u8>>(1)?,
                    r.get::<_, i64>(2)?,
                    r.get::<_, i64>(3)?,
                    r.get::<_, i64>(4)?,
                ))
            },
        )
        .optional()?;
    row.map(|(enc, member, granted_day, last_seen_day, revoked)| {
        Ok(ReaderRow {
            enc: arr32(enc)?,
            member: arr32(member)?,
            granted_day,
            last_seen_day,
            revoked: revoked != 0,
        })
    })
    .transpose()
}

pub(crate) fn reader_access(
    relay: &Relay,
    db: &Connection,
    id: &MailboxId,
    pk: &[u8; 32],
) -> Result<Access, RelayError> {
    let row = reader_row(db, id, pk)?.ok_or(RelayError::Forbidden)?;
    if row.revoked {
        return Err(RelayError::ReaderRevoked);
    }
    if member(db, id, &row.member)?.is_none() {
        return Err(RelayError::Forbidden);
    }
    let today = relay.today();
    if row.last_seen_day < today {
        db.execute(
            "UPDATE readers SET last_seen_day = ?3 WHERE mailbox = ?1 AND reader_sig = ?2",
            params![&id[..], &pk[..], today],
        )?;
    }
    Ok(Access::Reader { member: row.member })
}

pub(crate) fn read_access(
    relay: &Relay,
    db: &Connection,
    id: &MailboxId,
    pk: &[u8; 32],
) -> Result<Access, RelayError> {
    if member(db, id, pk)?.is_some() {
        return Ok(Access::Member);
    }
    if pending_member(db, id, pk)?.is_some() {
        return Ok(Access::Pending);
    }
    reader_access(relay, db, id, pk)
}

pub(crate) fn active_reader_of(
    db: &Connection,
    id: &MailboxId,
    pk: &[u8; 32],
) -> Result<Option<[u8; 32]>, RelayError> {
    Ok(reader_row(db, id, pk)?
        .filter(|r| !r.revoked)
        .map(|r| r.member))
}

fn drop_inbox(
    tx: &Connection,
    id: &MailboxId,
    reader: &[u8; 32],
    owner: &[u8; 32],
) -> Result<(), RelayError> {
    let mut gone = Vec::new();
    let mut to_reader = tx.prepare_cached(
        "DELETE FROM deliveries WHERE mailbox = ?1 AND recipient = ?2
         RETURNING recipient, sender, length(envelope)",
    )?;
    for row in to_reader.query_map(params![&id[..], &reader[..]], gone_row(id))? {
        gone.push(row?);
    }
    let mut from_reader = tx.prepare_cached(
        "DELETE FROM deliveries WHERE mailbox = ?1 AND recipient = ?2 AND sender = ?3
         RETURNING recipient, sender, length(envelope)",
    )?;
    for row in from_reader.query_map(params![&id[..], &owner[..], &reader[..]], gone_row(id))? {
        gone.push(row?);
    }
    uncount(tx, &gone)?;
    tx.execute(
        "DELETE FROM sender_seqs WHERE mailbox = ?1 AND sender = ?2",
        params![&id[..], &reader[..]],
    )?;
    Ok(())
}

fn gone_row(id: &MailboxId) -> impl Fn(&rusqlite::Row<'_>) -> rusqlite::Result<Gone> + '_ {
    move |r| {
        Ok(Gone {
            mailbox: id.to_vec(),
            recipient: r.get(0)?,
            sender: r.get(1)?,
            bytes: r.get(2)?,
        })
    }
}

pub(crate) fn charged_sender(
    db: &Connection,
    id: &MailboxId,
    sender: &[u8; 32],
) -> Result<[u8; 32], RelayError> {
    Ok(active_reader_of(db, id, sender)?.unwrap_or(*sender))
}

pub(crate) fn drop_readers_of(
    tx: &Connection,
    id: &MailboxId,
    member: &[u8; 32],
) -> Result<(), RelayError> {
    let readers: Vec<[u8; 32]> = {
        let mut stmt =
            tx.prepare_cached("SELECT reader_sig FROM readers WHERE mailbox = ?1 AND member = ?2")?;
        let rows = stmt.query_map(params![&id[..], &member[..]], |r| r.get::<_, Vec<u8>>(0))?;
        rows.map(|r| arr32(r?)).collect::<Result<_, _>>()?
    };
    for reader in &readers {
        drop_inbox(tx, id, reader, member)?;
    }
    tx.execute(
        "DELETE FROM readers WHERE mailbox = ?1 AND member = ?2",
        params![&id[..], &member[..]],
    )?;
    Ok(())
}

pub(crate) fn prune_readers(tx: &Connection, today: i64) -> Result<usize, RelayError> {
    let cutoff = today.saturating_sub(i64::from(READER_IDLE_DAYS));
    let stale: Vec<(MailboxId, [u8; 32], [u8; 32])> = {
        let mut stmt = tx.prepare_cached(
            "SELECT mailbox, reader_sig, member FROM readers WHERE last_seen_day < ?1 LIMIT ?2",
        )?;
        let rows = stmt.query_map(params![cutoff, PRUNE_BATCH], |r| {
            Ok((
                r.get::<_, Vec<u8>>(0)?,
                r.get::<_, Vec<u8>>(1)?,
                r.get::<_, Vec<u8>>(2)?,
            ))
        })?;
        rows.map(|r| {
            let (mailbox, reader, member) = r?;
            Ok((
                MailboxId::try_from(mailbox).map_err(|_| RelayError::Storage)?,
                arr32(reader)?,
                arr32(member)?,
            ))
        })
        .collect::<Result<_, RelayError>>()?
    };
    for (mailbox, reader, member) in &stale {
        drop_inbox(tx, mailbox, reader, member)?;
        tx.execute(
            "DELETE FROM readers WHERE mailbox = ?1 AND reader_sig = ?2",
            params![&mailbox[..], &reader[..]],
        )?;
    }
    Ok(stale.len())
}

pub(crate) async fn grant(State(relay): State<Relay>, body: Bytes) -> RelayResult {
    let req = verified::<ReaderGrant>(&relay, &body)?;
    let p = &req.payload;
    relay.check_fresh(p.timestamp)?;
    let owner = req.signer.sig_pk;
    if p.reader.sig_pk == owner {
        return Err(RelayError::BadRequest);
    }
    let mut db = relay.db.lock().expect("lock");
    let tx = db.transaction()?;
    let mb = mailbox(&tx, &p.mailbox)?;
    if !mb.sealed || member(&tx, &p.mailbox, &owner)?.is_none() {
        return Err(RelayError::Forbidden);
    }
    if mb.vault_id.unwrap_or(p.mailbox) != p.vault_id {
        return Err(RelayError::OtherVault);
    }
    if member(&tx, &p.mailbox, &p.reader.sig_pk)?.is_some()
        || pending_member(&tx, &p.mailbox, &p.reader.sig_pk)?.is_some()
    {
        return Err(RelayError::Forbidden);
    }
    match reader_row(&tx, &p.mailbox, &p.reader.sig_pk)? {
        Some(r) if !r.revoked && r.member == owner && r.enc == p.reader.enc_pk => {
            return ok(&());
        }
        Some(_) => return Err(RelayError::Forbidden),
        None => {}
    }
    let active: i64 = tx.query_row(
        "SELECT COUNT(*) FROM readers WHERE mailbox = ?1 AND member = ?2 AND revoked = 0",
        params![&p.mailbox[..], &owner[..]],
        |r| r.get(0),
    )?;
    if active as usize >= MAX_READERS_PER_MEMBER {
        return Err(RelayError::TooManyReaders);
    }
    relay.check_room_for_write(&tx, &mb)?;
    let today = relay.today();
    tx.execute(
        "INSERT INTO readers
             (mailbox, reader_sig, reader_enc, member, granted_day, last_seen_day, revoked)
         VALUES (?1, ?2, ?3, ?4, ?5, ?5, 0)",
        params![
            &p.mailbox[..],
            &p.reader.sig_pk[..],
            &p.reader.enc_pk[..],
            &owner[..],
            today
        ],
    )?;
    relay.touch(&tx, &p.mailbox, &mb, &owner)?;
    tx.commit()?;
    drop(db);
    relay.waiters.signal(&p.mailbox);
    ok(&())
}

pub(crate) async fn revoke(State(relay): State<Relay>, body: Bytes) -> RelayResult {
    let req = verified::<ReaderRevoke>(&relay, &body)?;
    let p = &req.payload;
    relay.check_fresh(p.timestamp)?;
    let signer = req.signer.sig_pk;
    let mut db = relay.db.lock().expect("lock");
    let tx = db.transaction()?;
    let mb = mailbox(&tx, &p.mailbox)?;
    let row = reader_row(&tx, &p.mailbox, &p.reader)?.ok_or(RelayError::Forbidden)?;
    let by_reader = signer == p.reader;
    let by_owner = signer == row.member && member(&tx, &p.mailbox, &signer)?.is_some();
    if !by_reader && !by_owner {
        return Err(RelayError::Forbidden);
    }
    if row.revoked {
        return ok(&());
    }
    tx.execute(
        "UPDATE readers SET revoked = 1, last_seen_day = ?3
         WHERE mailbox = ?1 AND reader_sig = ?2",
        params![&p.mailbox[..], &p.reader[..], relay.today()],
    )?;
    drop_inbox(&tx, &p.mailbox, &p.reader, &row.member)?;
    tx.execute(
        "DELETE FROM readers WHERE rowid IN
             (SELECT rowid FROM readers WHERE mailbox = ?1 AND member = ?2 AND revoked = 1
              ORDER BY last_seen_day DESC, rowid DESC LIMIT -1 OFFSET ?3)",
        params![&p.mailbox[..], &row.member[..], MAX_READER_TOMBSTONES],
    )?;
    if by_owner {
        relay.touch(&tx, &p.mailbox, &mb, &signer)?;
    }
    tx.commit()?;
    drop(db);
    relay.waiters.signal(&p.mailbox);
    ok(&())
}

pub(crate) async fn list(State(relay): State<Relay>, body: Bytes) -> RelayResult {
    let req = verified::<ReaderList>(&relay, &body)?;
    let p = &req.payload;
    relay.check_fresh(p.timestamp)?;
    let owner = req.signer.sig_pk;
    let db = relay.db.lock().expect("lock");
    let mb = mailbox(&db, &p.mailbox)?;
    if !members_of(&db, &p.mailbox)?
        .iter()
        .any(|m| m.sig_pk == owner)
    {
        return Err(RelayError::Forbidden);
    }
    relay.touch(&db, &p.mailbox, &mb, &owner)?;
    let mut stmt = db.prepare(
        "SELECT reader_sig FROM readers WHERE mailbox = ?1 AND member = ?2 ORDER BY reader_sig",
    )?;
    let keys = stmt
        .query_map(params![&p.mailbox[..], &owner[..]], |r| {
            r.get::<_, Vec<u8>>(0)
        })?
        .map(|r| arr32(r?))
        .collect::<Result<Vec<_>, RelayError>>()?;
    let mut readers = Vec::with_capacity(keys.len());
    for sig_pk in keys {
        let row = reader_row(&db, &p.mailbox, &sig_pk)?.ok_or(RelayError::Storage)?;
        readers.push(ReaderInfo {
            reader: IdentityPublic {
                sig_pk,
                enc_pk: row.enc,
            },
            granted_day: u32::try_from(row.granted_day).unwrap_or(0),
            last_seen_day: u32::try_from(row.last_seen_day).unwrap_or(0),
            revoked: row.revoked,
        });
    }
    ok(&ReadersResponse { readers })
}
