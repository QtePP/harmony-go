import localUnitTest from './LocalUnit.test';
import officePreviewTest from './OfficePreview.test';
import contextLedgerTest from './ContextLedger.test';
import localGateTest from './LocalGate.test';
import turnDetailTest from './TurnDetail.test';
import skillPayloadTest from './SkillPayload.test';
import cardAdvisorTest from './CardAdvisor.test';
import deviceStateRefreshTest from './DeviceStateRefresh.test';
import importFilesTest from './ImportFiles.test';

export default function testsuite() {
  localUnitTest();
  officePreviewTest();
  contextLedgerTest();
  localGateTest();
  turnDetailTest();
  skillPayloadTest();
  cardAdvisorTest();
  deviceStateRefreshTest();
  importFilesTest();
}
