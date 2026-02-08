local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local ProgressWidget = require("ui/widget/progresswidget")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local datetime = require("datetime")
local dbutils = require("dbutils")
local _ = require("gettext")
local N_ = _.ngettext
local FFIUtil = require("ffi/util")
local T = FFIUtil.template
local Screen = Device.screen

local LINE_COLOR = Blitbuffer.COLOR_GRAY_9
local BG_COLOR = Blitbuffer.COLOR_LIGHT_GRAY

-- Oh, hey, this one actually *is* an InputContainer!
local WeekProgress = InputContainer:extend{
    padding = Size.padding.fullscreen,
}

function WeekProgress:init()

    




    self.weeklyStats = self:getWeekProgressStats(self.week_diff)

    self.days_streak, self.weeks_streak = self:getCurrentBookStats()
    self.today_duration, self.today_pages = self:getTodayBookStats()


    self.weeks_streak = tostring(self.weeks_streak)
    self.today_pages = tostring(self.today_pages)
    self.small_font_face = Font:getFace("smallffont")
    self.medium_font_face = Font:getFace("ffont")
    self.large_font_face = Font:getFace("largeffont")
    self.screen_width = Screen:getWidth()
    self.screen_height = Screen:getHeight()
    if self.screen_width < self.screen_height then
        self.header_span = 20
        self.stats_span = 20
    else
        self.header_span = 0
        self.stats_span = 10
    end

    self.covers_fullscreen = true -- hint for UIManager:_repaint()
    self[1] = FrameContainer:new{
        width = self.screen_width,
        height = self.screen_height,
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding = 0,
        self:getStatusContent(self.screen_width),
    }
    -- We're full-screen, and the widget is built in a funky way, ensure dimen actually matches the full-screen,
    -- instead of only the content's effective area...
    self.dimen = Geom:new{ x = 0, y = 0, w = self.screen_width, h = self.screen_height }

    if Device:hasKeys() then
        -- don't get locked in on non touch devices
        self.key_events.AnyKeyPressed = { { Device.input.group.Any } }
    end
    if Device:isTouchDevice() then
        self.ges_events.Swipe = {
            GestureRange:new{
                ges = "swipe",
                range = function() return self.dimen end,
            }
        }
        self.ges_events.MultiSwipe = {
            GestureRange:new{
                ges = "multiswipe",
                range = function() return self.dimen end,
            }
        }
    end

    UIManager:setDirty(self, function()
        return "ui", self.dimen
    end)
end

function WeekProgress:getTotalStats(stats_day)
    local total_time = 0
    local total_pages = 0
    for i=1, stats_day do
        total_pages = total_pages + self.dates[i][1]
        total_time = total_time + self.dates[i][2]
    end
    return total_time, total_pages
end

function WeekProgress:getStatusContent(width)
    local title_bar = TitleBar:new{
        width = width,
        bottom_v_padding = 0,
        close_callback = not self.readonly and function() self:onClose() end,
        show_parent = self,
    }

    local week_title = ""
    local year = self.weeklyStats.year
    local week = self.weeklyStats.week

    if self.week_diff == 0 then
        week_title = "Текущая неделя"
    else 
        week_title = year .. " — неделя " .. week
    end


    return VerticalGroup:new{
        align = "left",
        title_bar,
        self:genSingleHeader(week_title),
        self:genSummaryWeek(width),
        self:genSingleHeader(_("Week progress")),
        self:genWeekStats(),
        self:genDoubleHeader(_("Today"), _("Streak")),
        self:genSummaryDay(width),
        self:genFooter(),
    }
end

function WeekProgress:genSingleHeader(title)
    local header_title = TextWidget:new{
        text = title,
        face = self.medium_font_face,
        fgcolor = LINE_COLOR,
    }
    local padding_span = HorizontalSpan:new{ width = self.padding }
    local line_width = (self.screen_width - header_title:getSize().w) / 2 - self.padding * 2
    local line_container = LeftContainer:new{
        dimen = Geom:new{ w = line_width, h = self.screen_height * (1/25) },
        LineWidget:new{
            background = BG_COLOR,
            dimen = Geom:new{
                w = line_width,
                h = Size.line.thick,
            }
        }
    }

    return VerticalGroup:new{

        HorizontalGroup:new{
            align = "center",
            padding_span,
            line_container,
            padding_span,
            header_title,
            padding_span,
            line_container,
            padding_span,
        },
        
    }
end

function WeekProgress:genDoubleHeader(title_left, title_right)
    local header_title_left = TextWidget:new{
        text = title_left,
        face = self.medium_font_face,
        fgcolor = LINE_COLOR,
    }
    local header_title_right = TextWidget:new{
        text = title_right,
        face = self.medium_font_face,
        fgcolor = LINE_COLOR,
    }
    local padding_span = HorizontalSpan:new{ width = self.padding }
    local line_width = (self.screen_width - header_title_left:getSize().w - header_title_right:getSize().w - self.padding * 7) / 4
    local line_container = LeftContainer:new{
        dimen = Geom:new{ w = line_width, h = self.screen_height * (1/25) },
        LineWidget:new{
            background = BG_COLOR,
            dimen = Geom:new{
                w = line_width,
                h = Size.line.thick,
            }
        }
    }

    return VerticalGroup:new{
        
        HorizontalGroup:new{
            align = "center",
            padding_span,
            line_container,
            padding_span,
            header_title_left,
            padding_span,
            line_container,
            padding_span,
            line_container,
            padding_span,
            header_title_right,
            padding_span,
            line_container,
            padding_span,
        },
        VerticalSpan:new{ width = Size.span.vertical_large, height = self.screen_height * (1/25) },
    }
end

function WeekProgress:genWeekStats()
    local second_in_day = 86400
    local now_time = os.time()
    --local user_duration_format = G_reader_settings:readSetting("duration_format")
    local user_duration_format = "letters"
    local height = Screen:scaleBySize(59)
    local statistics_container = CenterContainer:new{
        dimen = Geom:new{ w = self.screen_width , h = height },
    }
    local statistics_group = VerticalGroup:new{ align = "left" }
    local top_padding_span = HorizontalSpan:new{ width = Screen:scaleBySize(15) }
    local top_span_group = HorizontalGroup:new{
        align = "center",
        LeftContainer:new{
            dimen = Geom:new{ h = Screen:scaleBySize(30) },
            top_padding_span
        },
    }
    table.insert(statistics_group, top_span_group)

    local padding_span = HorizontalSpan:new{ width = Screen:scaleBySize(15) }
    local span_group = HorizontalGroup:new{
        align = "center",
        LeftContainer:new{
            dimen = Geom:new{ h = Screen:scaleBySize(self.stats_span) },
            padding_span
        },
    }

    -- Lines have L/R self.padding. Make this section even more indented/padded inside the lines
    local inner_width = self.screen_width - 4*self.padding
    local days = self.weeklyStats.days
    for i = 1, 7 do
        day = days[i]
        --date_format_show = datetime.shortDayOfWeekToLongTranslation[os.date("%a", diff_time)] .. os.date(" (%Y-%m-%d)", diff_time)

        local week_day = datetime.shortDayOfWeekToLongTranslation[os.date("%a", day.date_read)]
        local date_day = os.date("%d", day.date_read)
        date_day = tonumber(date_day)
        local month_name = datetime.shortMonthTranslation[os.date("%b", day.date_read)]   
        

        --local date_format_show = datetime.shortDayOfWeekToLongTranslation[os.date("%a", day.date_read)] .. os.date(" — %d.%m.%Y", day.date_read)

        local date_format_show = week_day .. ", " .. date_day .. " " .. month_name .. "."


        local pages_str = T(N_("1 page", "%1 pages", day.pages), day.pages)


        local total_group = HorizontalGroup:new{
            align = "center",
            LeftContainer:new{
                dimen = Geom:new{ w = inner_width , h = height * (1/3) },
                TextWidget:new{
                    padding = Size.padding.small,
                    text = date_format_show .. " — " .. datetime.secondsToClockDuration(user_duration_format, day.duration, true, true) .. " — " .. pages_str,
                    face = Font:getFace("smallffont"),
                },
            },
        }

        local max = self.weeklyStats.maxPagesInDays
        local val = day.pages
        local progress_width = 0
        if max > 0 then
            progress_width = math.floor(inner_width * val / max)
        end

        local titles_group = HorizontalGroup:new{
            align = "center",
            LeftContainer:new{
                dimen = Geom:new{ w = inner_width , h = height * (1/3) },
                ProgressWidget:new{
                    width = progress_width,
                    height = Screen:scaleBySize(14),
                    percentage = 1.0,
                    ticks = nil,
                    last = nil,
                    margin_h = 0,
                    margin_v = 0,
                }
            },
        }
        table.insert(statistics_group, total_group)
        table.insert(statistics_group, titles_group)
        table.insert(statistics_group, span_group)
    end
    table.insert(statistics_container, statistics_group)
    return CenterContainer:new{
        dimen = Geom:new{ w = self.screen_width, h = math.floor(self.screen_height * 0.55) },
        statistics_container,
    }
end

function WeekProgress:genSummaryDay(width)
    local height = Screen:scaleBySize(60)
    local statistics_container = CenterContainer:new{
        dimen = Geom:new{ w = width, h = height },
    }
    local statistics_group = VerticalGroup:new{ align = "left" }
    local tile_width = width * (1/4)
    local tile_height = height * (1/3)
    --local user_duration_format = G_reader_settings:readSetting("duration_format")
    local user_duration_format = "letters"

    local titles_group = HorizontalGroup:new{
        align = "center",

        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextWidget:new{
                text = _("Pages"),
                face = self.small_font_face,
            },
        },
        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextWidget:new{
                text = _("Time"),
                face = self.small_font_face,
            },
        },

        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextWidget:new{
                text = _("Days in a row"),
                face = self.small_font_face,
            },
        },
        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextWidget:new{
                text = _("Weeks in a row"),
                face = self.small_font_face,
            },
        },
        
    }

    local padding_span = HorizontalSpan:new{ width = Screen:scaleBySize(15) }


    local span_group = HorizontalGroup:new{
        align = "center",
        LeftContainer:new{
            dimen = Geom:new{ h = Size.span.horizontal_default },
            padding_span
        },
    }

    local data_group = HorizontalGroup:new{
        align = "center",

        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextWidget:new{
                text = self.today_pages,
                face = self.medium_font_face,
            },
        },
        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextWidget:new{
                text = datetime.secondsToClockDuration(user_duration_format, self.today_duration, true),
                face = self.medium_font_face,
            },
        },


        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextWidget:new{
                text = self.days_streak,
                face = self.medium_font_face,
            },
        },
        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextWidget:new{
                text = self.weeks_streak,
                face = self.medium_font_face,
            },
        },
        
    }
    table.insert(statistics_group, titles_group)
    table.insert(statistics_group, span_group)
    table.insert(statistics_group, data_group)
    table.insert(statistics_group, span_group)
    table.insert(statistics_group, span_group)
    table.insert(statistics_container, statistics_group)
    return CenterContainer:new{
        dimen = Geom:new{ w = self.screen_width , h = math.floor(self.screen_height * 0.11) },
        statistics_container,
    }
end

function WeekProgress:genSummaryWeek(width)
    local height = Screen:scaleBySize(70)
    local total_time = self.weeklyStats.time
    local total_pages = self.weeklyStats.pages
    local statistics_container = CenterContainer:new{
        dimen = Geom:new{ w = width, h = height },
    }
    local statistics_group = VerticalGroup:new{ align = "left" }
    local tile_width = width * (1/4)
    local tile_height = height * (1/3)
    --local user_duration_format = G_reader_settings:readSetting("duration_format")
    local user_duration_format = "letters"
    local total_group = HorizontalGroup:new{
        align = "center",
        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextBoxWidget:new{
                alignment = "center",
                text = _("Total\npages"),
                face = self.small_font_face,
                width = tile_width * 0.95,
            },

        },
        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextBoxWidget:new{
                alignment = "center",
                text = _("Total\ntime"),
                face = self.small_font_face,
                width = tile_width * 0.95,
            },
        },
        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextBoxWidget:new{
                alignment = "center",
                text = _("Average\npages/day"),
                face = self.small_font_face,
                width = tile_width * 0.95,
            }
        },
        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextBoxWidget:new{
                alignment = "center",
                text = _("Average\ntime/day"),
                face = self.small_font_face,
                width = tile_width * 0.95,
            }
        }
    }

    local padding_span = HorizontalSpan:new{ width = Screen:scaleBySize(15) }
    local span_group = HorizontalGroup:new{
        align = "center",
        LeftContainer:new{
            dimen = Geom:new{ h = Size.span.horizontal_default },
            padding_span
        },
    }


    local days_from_week_start = 7
    if self.week_diff == 0 then
        days_from_week_start = tonumber(os.date("%w", now_stamp))
        if days_from_week_start == 0 then
            days_from_week_start = 7
        end
    end

    local data_group = HorizontalGroup:new{
        align = "center",
        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextWidget:new{
                text = tostring(total_pages),
                face = self.medium_font_face,
            },
        },
        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextWidget:new{
                text = datetime.secondsToClockDuration(user_duration_format, math.floor(total_time), true),
                face = self.medium_font_face,
            },
        },
        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextWidget:new{
                text = tostring(math.floor(total_pages * (1/days_from_week_start))),
                face = self.medium_font_face,
            }
        },
        CenterContainer:new{
            dimen = Geom:new{ w = tile_width, h = tile_height },
            TextWidget:new{
                text = datetime.secondsToClockDuration(user_duration_format, math.floor(total_time) * (1/days_from_week_start), true),
                face = self.medium_font_face,
            }
        }
    }
    table.insert(statistics_group, total_group)
    table.insert(statistics_group, span_group)
    table.insert(statistics_group, data_group)
    table.insert(statistics_container, statistics_group)
    return CenterContainer:new{
        dimen = Geom:new{ w = self.screen_width , h = math.floor(self.screen_height * 0.11) },
        statistics_container,
    }
end

function WeekProgress:onSwipe(arg, ges_ev)
    if ges_ev.direction == "south" then
        -- Allow easier closing with swipe up/down
        self:onClose()
    elseif ges_ev.direction == "east" or ges_ev.direction == "west" or ges_ev.direction == "north" then
        -- no use for now
        do end -- luacheck: ignore 541
    else -- diagonal swipe
        -- trigger full refresh
        UIManager:setDirty(nil, "full")
        -- a long diagonal swipe may also be used for taking a screenshot,
        -- so let it propagate
        return false
    end
end

function WeekProgress:onClose()
    UIManager:close(self)
    return true
end


function WeekProgress:genFooter()
    local footer_height = math.floor(self.screen_height * 0.03)
    local forvard_enabled = true
    if self.week_diff >= 0 then
        forvard_enabled = false
    end

    local buttons_group = HorizontalGroup:new{
        align = "center",

        Button:new{
            icon = "chevron.left",
            callback = function() self:showPrevWeek() end,
            bordersize = 0,
            show_parent = self,
            icon_height = footer_height,
            height = footer_height,
        },
        
        HorizontalSpan:new{
            width = Screen:scaleBySize(32),
        },
        Button:new{
            text = "Текущая неделя",
            callback = function() self:showCurrentWeek() end,
            bordersize = 0,
            show_parent = self,
            height = footer_height,
            text_font_bold = false,
        },
        HorizontalSpan:new{
            width = Screen:scaleBySize(32),
        },
        Button:new{
            icon = "chevron.right",
            icon_height = footer_height,
            height = footer_height,
            callback = function() self:showNextWeek() end,
            bordersize = 0,
            show_parent = self,
            enabled = forvard_enabled,
        },
    }
    
    return CenterContainer:new{
        dimen = Geom:new{ w = self.screen_width, h = footer_height },
        buttons_group, 
    } 
end

function WeekProgress:showPrevWeek()
    UIManager:close(self)
    UIManager:show(self:new{
        week_diff = self.week_diff - 1
    })
    return true
end


function WeekProgress:showNextWeek()
    UIManager:close(self)
    UIManager:show(self:new{
        week_diff = self.week_diff + 1
    })
    return true
end

function WeekProgress:showCurrentWeek()
    UIManager:close(self)
    UIManager:show(self:new{
        week_diff = 0
    })
    return true
end


WeekProgress.onAnyKeyPressed = WeekProgress.onClose
-- For consistency with other fullscreen widgets where swipe south can't be
-- used to close and where we then allow any multiswipe to close, allow any
-- multiswipe to close this widget too.
WeekProgress.onMultiSwipe = WeekProgress.onClose










function WeekProgress:getWeekProgressStats(week_diff)
    local now_stamp = os.time()
    local one_day = 86400 -- one day in seconds
    local seconds_in_week = one_day * 7
    local current_weekday_num = tonumber(os.date("%w", now_stamp))
    local now_t = os.date("*t")
    local from_begin_day = now_t.hour *3600 + now_t.min*60 + now_t.sec
    
    if current_weekday_num == 0 then
        current_weekday_num = 7
    end

    local current_week_monday_stamp = now_stamp - one_day * (current_weekday_num - 1) - from_begin_day
    local selected_week_monday_stamp = current_week_monday_stamp + seconds_in_week * week_diff
    local selected_week_tuesday_stamp = selected_week_monday_stamp + one_day * 3
    local selected_year = tonumber(os.date("%Y", selected_week_tuesday_stamp))
    local selected_week = tonumber(os.date("%V", selected_week_tuesday_stamp))

    local weeklyStats = {
        pages = 0,
        time = 0,
        days = {},
        maxPagesInDays = 0,
        year = selected_year,
        week = selected_week
    }
    
    local days = {}
    local maxPagesInDays = 0
    local pages = 0
    local time = 0
    local selected_week_next_monday_stamp = selected_week_monday_stamp + seconds_in_week
    local result_week = dbutils.getDayStatisticsBetweenDates(selected_week_monday_stamp, selected_week_next_monday_stamp)


    local num = 1

    for i = 1, 7 do
        local start_day = selected_week_monday_stamp + one_day * (i - 1)
        local end_day = start_day + one_day
        local day_date = os.date("%Y-%m-%d", start_day)
        local day_pages = 0
        local day_time = 0

        if result_week then
            for d = num, #result_week.dates do
                if result_week[1][d] == day_date then
                    day_pages = tonumber(result_week.pages[d])
                    if day_pages == nil then day_pages = 0 end

                    day_time = tonumber(result_week.durations[d])
                    if day_time == nil then day_time = 0 end
                    num = num + 1

                    break
                end
            end
            
        end

        local dailyStats = {
            pages = day_pages,
            duration = day_time,
            date_read = start_day
        }

        table.insert(days, i, dailyStats)

        pages = pages + day_pages
        time = time + day_time

        if maxPagesInDays < day_pages then
            maxPagesInDays = day_pages
        end
    end

    weeklyStats.days = days
    weeklyStats.pages = pages
    weeklyStats.time = time
    weeklyStats.maxPagesInDays = maxPagesInDays
    return weeklyStats
end







function WeekProgress:getCurrentBookStats()
    if self.days_streak == nil or self.weeks_streak == nil then
        self.days_streak = 0

        local today = os.date("%Y-%m-%d")
        local yesterday = os.date("%Y-%m-%d", os.time() - 86400)

        local all_days_data = dbutils.getAllDays()
        local all_days = all_days_data and all_days_data["days"] or {}
        local last_read_day = all_days[1]

        if last_read_day == today or last_read_day == yesterday then
            for i, day in ipairs(all_days) do 
                local day_ts = datetime.stringToSeconds(day)
                local next_day = os.date("%Y-%m-%d", day_ts + 86400)
                if i == 1 or next_day == all_days[i - 1] then
                    self.days_streak = self.days_streak + 1
                else 
                    break
                end
            end
        end


        self.weeks_streak = 0

        local current_week = os.date("%Y-%W")
        local last_week = os.date("%Y-%W", os.time() - 7 * 86400)

        local all_weeks_data = dbutils.getAllWeeks()
        local all_weeks = all_weeks_data and all_weeks_data["weeks"] or {}
        local last_read_week = all_weeks[1]

        if last_read_week == current_week or last_read_week == last_week then
            for i, week in ipairs(all_weeks) do 

                if i == 1 then
                    self.weeks_streak = self.weeks_streak + 1
                else
                    local year_str, week_num_str = week:match("(%d+)-(%d+)")
                    local year = tonumber(year_str)
                    local week_num = tonumber(week_num_str)

                    local next_read_week = all_weeks[i - 1]
                    local next_read_week_year_str, next_read_week_num_str = next_read_week:match("(%d+)-(%d+)")
                    local next_read_week_year = tonumber(next_read_week_year_str)
                    local next_read_week_num = tonumber(next_read_week_num_str)

                    if next_read_week_year == year and next_read_week_num == week_num + 1 then
                        self.weeks_streak = self.weeks_streak + 1
                    elseif next_read_week_year == year + 1 and next_read_week_num == 0 and week_num >= 52 then
                        self.weeks_streak = self.weeks_streak + 1
                    else
                        break
                    end
                end
            end
        end
        return self.days_streak, self.weeks_streak
    else 
        return self.days_streak, self.weeks_streak
    end
end


function WeekProgress:getTodayBookStats()
    if self.today_duration == nil or self.today_pages == nil then
        local now_stamp = os.time()
        local now_t = os.date("*t")
        local from_begin_day = now_t.hour * 3600 + now_t.min * 60 + now_t.sec
        local start_today_time = now_stamp - from_begin_day
        local today_pages, today_duration = dbutils.getTodayBookData(start_today_time)
        if today_pages == nil then
            today_pages = 0
        end
        if today_duration == nil then
            today_duration = 0
        end
        today_duration = tonumber(today_duration)
        today_pages = tonumber(today_pages)
        return today_duration, today_pages
    else 
        return self.today_duration, self.today_pages
    end
end

















return WeekProgress
