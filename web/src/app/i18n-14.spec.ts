import { describe, expect, it } from 'vitest';
import { v14En, v14Pt } from './i18n-14';

describe('battDetail', () => {
  it('traduz os lados e o estojo', () => {
    expect(v14Pt.v14.battDetail('L: 80%, R: 75%')).toBe('E: 80%, D: 75%');
    expect(v14Pt.v14.battDetail('L 80%, R 75%, case 40%')).toBe('E 80%, D 75%, estojo 40%');
    expect(v14Pt.v14.battDetail('Low')).toBe('Low');
    expect(v14En.v14.battDetail('L: 80%, R: 75%')).toBe('L: 80%, R: 75%');
  });
});
