// elimu/app/settings/settingsSections.jsx -- hands the Settings hub the existing setup screens. A section still only shows when its module
// is registered and the person holds its action (see app/navigation/settingsRegistry.js).
import React from 'react';
import { registerModule } from '../../registry.js';
import { ElimuProvider } from '../../shared/hooks/ElimuContext';
import ElimuSettingsPage from '../../pages/ElimuSettingsPage.jsx';
import AcademicSetupPage from '../../academic/pages/AcademicSetupPage';
import AttendanceSettingsPage from '../../attendance/pages/AttendanceSettingsPage';
import TimetableSetupPage from '../../timetable/pages/TimetableSetupPage';
import ElimuFeeSetupPage from '../../finance/pages/ElimuFeeSetupPage';
import AccessPage from '../../shared/pages/AccessPage';
import ErrorBoundary from '../../components/ErrorBoundary.jsx';
import LicenceGate from '../../components/LicenceGate.jsx';

// The same guards the other pages get: a crash stays inside the section, and an ended subscription blocks it.
const page = (el) => <ErrorBoundary><LicenceGate>{el}</LicenceGate></ErrorBoundary>;
const inSchool = (el) => page(<ElimuProvider>{el}</ElimuProvider>);   // attendance, timetable and access screens need this context

registerModule({ key: 'foundation', settingsSections: [
  { key: 'school', element: page(<ElimuSettingsPage />) },
  { key: 'academic', element: page(<AcademicSetupPage />) },
  { key: 'attendance', element: inSchool(<AttendanceSettingsPage />) },
  { key: 'timetable', element: inSchool(<TimetableSetupPage />) },
  { key: 'finance', element: page(<ElimuFeeSetupPage />) },
  { key: 'users_roles', element: inSchool(<AccessPage />) },
] });
