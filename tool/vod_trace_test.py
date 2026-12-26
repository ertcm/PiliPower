# Copyright (c) 2026 ertcm
# SPDX-License-Identifier: LicenseRef-MITNC-1.0 (see ../LICENSE-MITNC)
import unittest
from vod_trace import summarize


class VodTraceTest(unittest.TestCase):
    def test_differentiate_measurement_and_actual_failure(self):
        events = list(summarize([
            '104 vod run=2 step=1 ms=0 qn=80 codec=av1 event=open policy=auto_safe',
            '110 vod run=2 step=1 event=rangeProbe track=video status=206 ms=340',
            '111 vod run=2 step=1 event=error track=audio ms=5290 reason=timeout status=0',
            '112 vod run=2 step=1 event=endFile mpvError=-16 endReason=4 ms=5321',
            '113 vod run=2 step=2 event=restart hw=software ms=986',
        ]))
        self.assertEqual(len(events), 5)
        self.assertIn('rangeProbe track=video status=206', events[1])
        self.assertIn('error track=audio reason=timeout status=0', events[2])
        self.assertIn('mpvError=-16', events[3])
        self.assertIn('step=2 ms=986 restart hw=software', events[4])

    def test_reject_non_schema_data(self):
        private = 'sensitive_fake'
        rows = [
            f'1 vod run=1 step=2 ms=21 event=error reason={private} raw={private}',
            f'2 vod run=1 step=2 ms=22 event=rangeProbe server={private} status=https://{private}',
            f'3 vod run=1 step=2 ms=23 event=retry reason={private}',
            f'4 vod run=1 step=2 ms=24 event={private}',
            f'5 vod run={private} step=2 ms=25 event=open',
            '6 vod run=1 step=2 ms=26 event=open audioId=12345678901234',
            f'7 dm text={private}',
        ]
        result = list(summarize(rows))
        self.assertEqual(len(result), 4)
        self.assertNotIn(private, str(result))
        self.assertNotIn('123456', str(result))

    def test_candidates_are_opt_in_and_corrupt_lines_ignored(self):
        rows = ['1 vod run=3 step=1 ms=10 event=candidate result=range index=1',
                'corrupt', '1 vod run=3 step=1 event=open ms=8 ' + 'x' * 2048]
        self.assertEqual(list(summarize(rows)), [])
        self.assertEqual(len(list(summarize(rows, True))), 1)


if __name__ == '__main__':
    unittest.main()
