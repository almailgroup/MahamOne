import { useCallback, useEffect, useRef, useState, type FormEvent, type ReactNode } from 'react';
import { toast } from 'sonner';
import { t } from '@/i18n';
import { normalizeDigits } from '@/lib/money';
import { Button } from '@/components/ui/button';
import { Field, Input, Switch } from '@/components/ui/form';
import {
  Dialog,
  DialogBody,
  DialogContent,
  DialogFooter,
  useConfirm,
} from '@/components/ui/overlay';
import { cloudErrorMessage, type CloudApi, type TasksAccess } from '@/cloud/api';
import { FormError } from './auth-shell';

/** Where an admin turns on two-step sign-in, which Maham Tasks asks of them. */
const TWO_STEP_PAGE = 'https://tasks.mahamone.com/profile';

/** Somebody on the Team page: a member, or an address invited to the company. */
export interface TasksPerson {
  userId?: string;
  email: string;
  name?: string;
}

export interface TasksSwitch {
  /** The switch can be shown and turned (after the code, if it is still to be asked). */
  ready: boolean;
  /** Two-step sign-in has to be turned on first. */
  setup: boolean;
  placeOf: (person: TasksPerson) => 'in' | 'invited' | 'out';
  /** Asks before locking somebody out, and for the code when needed. False when it wasn't done. */
  turn: (person: TasksPerson, on: boolean) => Promise<boolean>;
  /** After somebody leaves the company: whether Maham Tasks goes too. */
  offerOff: (person: TasksPerson) => Promise<void>;
  dialog: ReactNode;
}

/**
 * "Also in Maham Tasks" on the Team page. Maham Tasks decides who may turn it:
 * one of its own admins, signed in with two-step sign-in. Null for everybody
 * else, and until the owner has run the script that adds it.
 */
export function useTasksSwitch(api: CloudApi | null, manage: boolean): TasksSwitch | null {
  const confirm = useConfirm();
  const [access, setAccess] = useState<TasksAccess | null>(null);
  const [asking, setAsking] = useState(false);
  const answer = useRef<((confirmed: boolean) => void) | null>(null);

  const load = useCallback(async (): Promise<TasksAccess | null> => {
    if (!api || !manage) return null;
    // The team is what this page is for: without an answer, only the switch is missing.
    const fresh = await api.tasksAccess().catch(() => null);
    setAccess(fresh);
    return fresh;
  }, [api, manage]);

  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect -- set once the cloud has answered
    void load();
  }, [load]);

  if (!api || !manage || !access) return null;

  const find = (from: TasksAccess, person: TasksPerson) => {
    const email = person.email.trim().toLowerCase();
    if (from.people.some((p) => (person.userId ? p.id === person.userId : p.email === email))) {
      return 'in';
    }
    return from.invites.includes(email) ? 'invited' : 'out';
  };

  /** This session with the authenticator app's code: asked once, then known. */
  const secondStep = () => {
    if (access.state === 'ready') return Promise.resolve(true);
    return new Promise<boolean>((resolve) => {
      answer.current = resolve;
      setAsking(true);
    });
  };
  const close = (confirmed: boolean) => {
    setAsking(false);
    answer.current?.(confirmed);
    answer.current = null;
  };

  const set = async (person: TasksPerson, on: boolean): Promise<boolean> => {
    if (!(await secondStep())) return false;
    const name = person.name || person.email;
    try {
      const now = await api.setTasksAccess(on, person);
      toast.success(
        now === 'off'
          ? t('{name} is no longer in Maham Tasks', { name })
          : now === 'in'
            ? t('{name} is in Maham Tasks', { name })
            : t('{name} is invited. They join by signing in to Maham Tasks with this account.', {
                name,
              }),
      );
      return true;
    } catch (err) {
      toast.error(cloudErrorMessage(err));
      return false;
    } finally {
      await load();
    }
  };

  const askOff = (title: string, cancelLabel?: string) =>
    confirm({
      title,
      description: t(
        'They are locked out of Maham Tasks at once. Their tasks, chats and notes are kept, and come back if you turn it on again.',
      ),
      confirmLabel: t('Turn off'),
      cancelLabel,
      danger: true,
    });

  return {
    ready: access.state !== 'setup',
    setup: access.state === 'setup',
    placeOf: (person) => find(access, person),
    turn: async (person, on) => {
      const name = person.name || person.email;
      if (
        !on &&
        find(access, person) === 'in' &&
        !(await askOff(t('Turn off Maham Tasks for {name}?', { name })))
      ) {
        return false;
      }
      return set(person, on);
    },
    offerOff: async (person) => {
      if (find(access, person) === 'out') return;
      const name = person.name || person.email;
      if (access.state === 'setup') {
        toast.warning(t('{name} is still in Maham Tasks.', { name }));
        return;
      }
      const ok = await askOff(
        t('Turn off Maham Tasks for {name} too?', { name }),
        t('Keep them in Maham Tasks'),
      );
      if (ok) await set(person, false);
    },
    dialog: asking ? <SecondStepDialog api={api} onDone={close} /> : null,
  };
}

/** Under a member: the switch, or nothing for the reader's own row. */
export function TasksSwitchRow({ tasks, person }: { tasks: TasksSwitch; person: TasksPerson }) {
  const [busy, setBusy] = useState(false);
  const place = tasks.placeOf(person);
  const name = person.name || person.email;
  return (
    <Switch
      className="basis-full ps-12"
      checked={place !== 'out'}
      disabled={busy}
      onChange={(on) => {
        setBusy(true);
        void tasks.turn(person, on).finally(() => setBusy(false));
      }}
      label={
        <>
          {t('Also in Maham Tasks')}
          <span className="sr-only">{`: ${name}`}</span>
        </>
      }
      description={
        place === 'invited' ? t('Invited. They join by signing in to Maham Tasks.') : undefined
      }
    />
  );
}

/** For a Maham Tasks admin without two-step sign-in: why there is no switch yet. */
export function TasksSetupNote() {
  return (
    <p className="text-sm text-slate-500">
      {t(
        'You can also choose here who is in Maham Tasks. Turn on two-step sign-in there first, then reload this page.',
      )}{' '}
      <a
        href={TWO_STEP_PAGE}
        target="_blank"
        rel="noopener noreferrer"
        className="text-primary-700 font-medium hover:underline"
      >
        {t('Open Maham Tasks')}
      </a>
    </p>
  );
}

function SecondStepDialog({
  api,
  onDone,
}: {
  api: CloudApi;
  onDone: (confirmed: boolean) => void;
}) {
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setError('');
    if (!/^\d{6}$/.test(code)) return setError(t('Enter the 6 digits from your app.'));
    setBusy(true);
    try {
      if (await api.confirmSecondStep(code)) return onDone(true);
      setError(t('That code isn’t right. Enter the one your app shows now.'));
    } catch (err) {
      setError(cloudErrorMessage(err));
    }
    setCode('');
    setBusy(false);
  };
  return (
    <Dialog open onOpenChange={(open) => !open && onDone(false)}>
      <DialogContent
        title={t('Enter your code')}
        description={t(
          'Changing who is in Maham Tasks needs the 6-digit code from your authenticator app.',
        )}
        size="sm"
      >
        <form onSubmit={(e) => void submit(e)} noValidate>
          <DialogBody className="space-y-4">
            <Field label={t('Code')}>
              {(id) => (
                <Input
                  id={id}
                  value={code}
                  onChange={(e) => setCode(normalizeDigits(e.target.value).replace(/\D/g, ''))}
                  inputMode="numeric"
                  autoComplete="one-time-code"
                  autoFocus
                  maxLength={6}
                  dir="ltr"
                  className="rtl:text-end"
                />
              )}
            </Field>
            <FormError>{error}</FormError>
          </DialogBody>
          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => onDone(false)}>
              {t('Cancel')}
            </Button>
            <Button type="submit" loading={busy}>
              {t('Continue')}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  );
}
