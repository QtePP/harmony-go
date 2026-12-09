import localUnitTest from './LocalUnit.test';
import officePreviewTest from './OfficePreview.test';
import contextLedgerTest from './ContextLedger.test';
import localGateTest from './LocalGate.test';
import turnDetailTest from './TurnDetail.test';
import skillPayloadTest from './SkillPayload.test';
import deviceStateRefreshTest from './DeviceStateRefresh.test';

export default function testsuite() {
  localUnitTest();
  officePreviewTest();
  contextLedgerTest();
  localGateTest();
  turnDetailTest();
  skillPayloadTest();
  deviceStateRefreshTest();
}
