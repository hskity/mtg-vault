import unittest
from summarize_scan_performance import summarize, trace_rows


class ScanPerformanceTests(unittest.TestCase):
    def test_outcomes_missing_values_and_nearest_rank(self):
        rows = [{'outcome': 'draft_kept', 'performance': {'milestones_ms': {'saved': n}}} for n in range(1, 21)]
        rows += [{'outcome': 'duplicate_rejected', 'performance': {'milestones_ms': {'finished': 1}}}]
        result = summarize(rows, label='controlled', environment='test')
        metric = result['outcomes']['draft_kept']['metrics']['milestones_ms.saved']
        self.assertEqual(metric, {'n': 20, 'p50_ms': 10.5, 'p95_ms': 19})
        self.assertNotIn('milestones_ms.first_result_frame', result['outcomes']['draft_kept']['metrics'])
        self.assertEqual(result['outcomes']['duplicate_rejected']['n'], 1)

    def test_repeated_ocr_passes_and_incomplete_attempt_are_not_zero(self):
        names = ['capture_start', 'native_ocr_start', 'native_ocr_done', 'native_ocr_start', 'native_ocr_done', 'attempt_end']
        events = [dict(session='s', cycle=0, attempt=1, event=name, t_us=i*1000, outcome='not_found') for i, name in enumerate(names)]
        events += [dict(session='s', cycle=0, attempt=2, event='capture_start', t_us=9000)]
        rows = trace_rows(events)
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]['performance']['phases_ms']['native_ocr'], 2)
        self.assertNotIn('persistence', rows[0]['performance']['phases_ms'])

    def test_partial_native_passes_are_not_reported_as_full_ocr(self):
        rows = [{'outcome':'not_found','performance':{'phases_ms':{'native_ocr':50},'phase_complete':{'native_ocr':False}}}]
        report = summarize(rows,label='partial',environment='test')
        self.assertNotIn('phases_ms.native_ocr',report['outcomes']['not_found']['metrics'])

    def test_frame_delay_is_separate_from_persistence(self):
        report = summarize([{'outcome':'draft_kept','performance':{'milestones_ms':{'first_result':100,'first_result_frame':116,'saved':400,'saved_result_frame':410},'phases_ms':{'persistence':300}}}],label='test',environment='mock')
        self.assertEqual(report['outcomes']['draft_kept']['metrics']['frame_delay_ms.first_result']['p50_ms'],16)
        self.assertEqual(report['outcomes']['draft_kept']['metrics']['phases_ms.persistence']['p50_ms'],300)


if __name__ == '__main__':
    unittest.main()
