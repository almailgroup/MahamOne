import { useLiveQuery } from 'dexie-react-hooks';
import { db } from '@/db/db';
import { loadRegister, upcomingCompliance } from '@/db/renewals';
import { useCompany } from '@/app/company';
import { useCloudLink, useServerFeature } from '@/cloud/hooks';
import { registerExtrasOn } from '@/lib/compliance';
import { today } from '@/lib/dates';
import { useAppAccess } from '@/suite/current-app';

/**
 * Whether the person is shown employees, their papers and confidential
 * ones: only where Maham People opens for them (`useAppAccess`), never where
 * the owner turned it off (the cloud still sends them to admins and
 * accountants), nor before their role is known.
 */
export function useSeesPeople(): boolean {
  return useAppAccess().people !== 'none';
}

/**
 * Every tracked document (register records and employees' papers); an
 * employee's papers and confidential ones only for someone who opens People.
 */
export function useRegister() {
  const company = useCompany();
  const people = useSeesPeople();
  return useLiveQuery(() => loadRegister(company.id, { people }), [company.id, people]);
}

/**
 * The compliance calendar for the next `days` days, with what is overdue; an
 * employee's papers and confidential ones only for someone who opens People.
 */
export function useComplianceCalendar(days = 90) {
  const company = useCompany();
  const people = useSeesPeople();
  return useLiveQuery(
    () => upcomingCompliance(company, today(), days, { people }),
    [company, days, people],
  );
}

/** The company's vehicles, archived ones too. */
export function useVehicles() {
  const company = useCompany();
  return useLiveQuery(
    () => db.vehicles.where('companyId').equals(company.id).toArray(),
    [company.id],
  );
}

/**
 * The register's extras: whether the company keeps contracts, customers'
 * papers, vehicles and confidential documents (Compliance → Settings), and
 * whether its cloud can keep vehicles and confidential documents yet (always
 * for a company kept on this device only; `checking` until that is known).
 */
export function useRegisterExtras(): { on: boolean; cloudReady: boolean; checking: boolean } {
  const company = useCompany();
  const cloudReady = useServerFeature(company.id, 'tables_v16');
  const checking = useCloudLink(company.id) === undefined;
  return { on: registerExtrasOn(company), cloudReady, checking };
}
