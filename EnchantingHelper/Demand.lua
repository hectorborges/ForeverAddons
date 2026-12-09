EnchantingHelperMarket = {}
function EnchantingHelperMarket.Score(id, cut)
    local sample = EnchantingHelperDemandData[cut]
    if not sample or GetServerTime() - sample.stamp > 172800 then return end
    local counts = sample[id]
    if counts then return math.min(1, counts[1] / counts[2]) end
end
function EnchantingHelperMarket.Label(score)
    if score == nil then return "Unknown" end
    if score >= 0.5 then return "High" end
    if score >= 0.1 then return "Medium" end
    return "Low"
end
function EnchantingHelperMarket.Source(cut)
    return ("US PvE %s, %s UTC"):format(cut == 15 and "Blackwater" or "Alliance",
        date("!%b %d %H:%M", EnchantingHelperDemandData[cut].stamp))
end
