export const checked = { version: '0.1.23', date: '2026-10-27' };

export interface DocPage {
  slug: string;
  title: string;
  label?: string;
  summary: string;
  related: string[];
}

export interface DocSection {
  id: string;
  title: string;
  pages: DocPage[];
}

export const sections: DocSection[] = [
  {
    id: 'start',
    title: 'Start',
    pages: [
      {
        slug: 'what-is-zafe',
        title: 'What Zafe is',
        label: 'What is Zafe',
        summary: 'A shielded Zcash wallet that a group controls together from their devices.',
        related: ['create-a-vault', 'security', 'servers'],
      },
      {
        slug: 'create-a-vault',
        title: 'Create a vault',
        summary: 'Pick the members and the approval rule, then invite your co-signers.',
        related: ['join-a-vault', 'safety-words', 'backups'],
      },
      {
        slug: 'join-a-vault',
        title: 'Join a vault',
        summary: 'Open the invite a co-signer sent you, then compare safety words.',
        related: ['safety-words', 'backups', 'create-a-vault'],
      },
      {
        slug: 'safety-words',
        title: 'Compare safety words',
        label: 'Safety words',
        summary: 'Four words prove that every device in the setup talks to the same people.',
        related: ['create-a-vault', 'join-a-vault', 'lost-phone'],
      },
      {
        slug: 'backups',
        title: 'Back up your key share',
        label: 'Backups',
        summary: 'An encrypted file and 12 words let you restore your seat on a new device.',
        related: ['lost-phone', 'security', 'create-a-vault'],
      },
      {
        slug: 'desktop',
        title: 'Zafe on a computer',
        label: 'Desktop',
        summary: 'Windows, Linux and macOS: a password protects your share, one seat lives on one device.',
        related: ['backups', 'security', 'phone-and-computer'],
      },
      {
        slug: 'phone-and-computer',
        title: 'Phone and computer',
        summary: 'Link a computer to your phone: it views and drafts, your phone approves.',
        related: ['desktop', 'send', 'security'],
      },
    ],
  },
  {
    id: 'payments',
    title: 'Payments',
    pages: [
      {
        slug: 'receive',
        title: 'Receive ZEC',
        label: 'Receive',
        summary: 'Share the vault’s address. Every member sees what arrives.',
        related: ['send', 'what-is-zafe'],
      },
      {
        slug: 'send',
        title: 'Send a payment',
        label: 'Send',
        summary: 'Propose it, enough members approve it, and it goes out on its own.',
        related: ['approve', 'waiting-and-expired', 'receive'],
      },
      {
        slug: 'approve',
        title: 'Approve a payment',
        label: 'Approve',
        summary: 'Your device rebuilds the transaction and checks it before you sign.',
        related: ['send', 'waiting-and-expired', 'security'],
      },
      {
        slug: 'waiting-and-expired',
        title: 'Finish a waiting or expired payment',
        label: 'Waiting and expired',
        summary: 'Why a payment waits, how long it can, and what to do when it expires.',
        related: ['approve', 'send', 'troubleshooting'],
      },
    ],
  },
  {
    id: 'phones',
    title: 'Devices',
    pages: [
      {
        slug: 'lost-phone',
        title: 'Replace a lost device',
        label: 'Lost device',
        summary: 'Restore your backup, or let the other signers replace you with your new device.',
        related: ['backups', 'change-signers', 'safety-words'],
      },
      {
        slug: 'change-signers',
        title: 'Add, remove or replace a signer',
        label: 'Change signers',
        summary: 'Signers approve the change, the vault gets a new address and the money moves.',
        related: ['lost-phone', 'safety-words', 'backups'],
      },
    ],
  },
  {
    id: 'servers',
    title: 'Servers',
    pages: [
      {
        slug: 'servers',
        title: 'Choose a server',
        summary: 'What the vault’s server does, what it sees, and whose to use.',
        related: ['move-servers', 'run-a-server', 'tor'],
      },
      {
        slug: 'move-servers',
        title: 'Move to another server',
        summary: 'Take the vault to a new server. Funds stay where they are.',
        related: ['servers', 'run-a-server', 'troubleshooting'],
      },
    ],
  },
  {
    id: 'run-a-server',
    title: 'Run a server',
    pages: [
      {
        slug: 'run-a-server',
        title: 'Run your own server',
        summary: 'One Docker container and one SQLite file, behind HTTPS on your domain.',
        related: ['servers', 'move-servers', 'security'],
      },
    ],
  },
  {
    id: 'privacy-security',
    title: 'Privacy & security',
    pages: [
      {
        slug: 'tor',
        title: 'Use Tor',
        summary: 'Hide this device’s IP address from the servers Zafe talks to.',
        related: ['servers', 'security', 'troubleshooting'],
      },
      {
        slug: 'security',
        title: 'Know what keeps funds safe',
        label: 'Security',
        summary: 'Who can do what, what is checked where, and what isn’t done yet.',
        related: ['approve', 'backups', 'servers'],
      },
    ],
  },
  {
    id: 'help',
    title: 'Help',
    pages: [
      {
        slug: 'updates',
        title: 'Update Zafe',
        label: 'Updates',
        summary: 'Keep every device in the vault on a current version. NU8 needs Zafe 0.1.31.',
        related: ['troubleshooting', 'move-servers'],
      },
      {
        slug: 'troubleshooting',
        title: 'Fix common problems',
        label: 'Troubleshooting',
        summary: 'What the app’s messages mean and what to do about each.',
        related: ['waiting-and-expired', 'move-servers', 'updates'],
      },
    ],
  },
];

export const popular = ['create-a-vault', 'send', 'lost-phone', 'run-a-server'];

export const allPages: DocPage[] = sections.flatMap((s) => s.pages);

export function docHref(slug: string): string {
  return `/docs/${slug}`;
}

export function findPage(slug: string): { page: DocPage; section: DocSection } {
  for (const section of sections) {
    const page = section.pages.find((p) => p.slug === slug);
    if (page) return { page, section };
  }
  throw new Error(`no docs page "${slug}" in src/docs/pages.ts`);
}
