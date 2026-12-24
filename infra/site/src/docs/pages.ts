export const checked = '2026-12-24';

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
        summary: 'A Zcash wallet that a group controls together from their phones.',
        related: ['create-a-vault', 'spending-policy', 'security'],
      },
      {
        slug: 'create-a-vault',
        title: 'Create a vault',
        summary: 'Pick the signers and the approval rule, then invite the others.',
        related: ['join-a-vault', 'safety-words', 'backups'],
      },
      {
        slug: 'join-a-vault',
        title: 'Join a vault',
        summary: 'Open the invite another signer sent you, then compare safety words.',
        related: ['safety-words', 'backups', 'create-a-vault'],
      },
      {
        slug: 'safety-words',
        title: 'Compare safety words',
        label: 'Safety words',
        summary: 'Four words prove that every device in the setup talks to the same people.',
        related: ['create-a-vault', 'join-a-vault', 'change-signers'],
      },
      {
        slug: 'backups',
        title: 'Back up your key',
        label: 'Backups',
        summary: 'An encrypted file and 12 words let you restore your key on a new phone.',
        related: ['lost-phone', 'security', 'create-a-vault'],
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
        summary: 'Share the vault’s address. Anyone who has it can see the vault’s balance and payments.',
        related: ['send', 'what-is-zafe'],
      },
      {
        slug: 'send',
        title: 'Send a payment',
        label: 'Send',
        summary: 'Propose it. Once enough signers approve, it goes out.',
        related: ['approve', 'waiting-and-expired', 'receive'],
      },
      {
        slug: 'approve',
        title: 'Approve a payment',
        label: 'Approve',
        summary: 'One tap, after your phone has checked the real transaction.',
        related: ['send', 'waiting-and-expired', 'security'],
      },
      {
        slug: 'waiting-and-expired',
        title: 'Follow or cancel a payment',
        label: 'Waiting and expired',
        summary: 'What each status means, how long a payment has, and how to stop one.',
        related: ['approve', 'send', 'spending-policy'],
      },
      {
        slug: 'spending-policy',
        title: 'Set a spending policy',
        label: 'Spending policy',
        summary: 'Make payments over a limit wait, so any signer has time to cancel one.',
        related: ['send', 'waiting-and-expired', 'change-signers'],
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
        summary: 'Keep every phone in the vault on a current version.',
        related: ['old-vaults', 'troubleshooting'],
      },
      {
        slug: 'old-vaults',
        title: 'Move money out of an old vault',
        label: 'Old vaults',
        summary: 'For vaults made with Zafe 0.1.31 or earlier. Do this before you update.',
        related: ['updates', 'create-a-vault', 'receive'],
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
