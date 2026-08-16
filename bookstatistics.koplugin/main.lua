local BD = require("ui/bidi")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local Device = require("device")
local Dispatcher = require("dispatcher")
local DocSettings = require("docsettings")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local KeyValuePage = require("ui/widget/keyvaluepage")
local Math = require("optmath")
local ReadHistory = require("readhistory")
local SQ3 = require("lua-ljsqlite3/init")
local SyncService = require("frontend/apps/cloudstorage/syncservice")

local UIManager = require("ui/uimanager")
local Widget = require("ui/widget/widget")
local datetime = require("datetime")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local C_ = _.pgettext
local N_ = _.ngettext
local T = ffiUtil.template
local YearProgress = require("yearprogress")
local WeekProgress = require("weekprogress")
local Utf8Proc = require("ffi/utf8proc")
local BookStatusWidget = require("ui/widget/bookstatuswidget")
local ReaderStatus = require("apps/reader/modules/readerstatus")
local filemanagerutil = require("apps/filemanager/filemanagerutil")
local FileManager = require("apps/filemanager/filemanager")
local PathChooser = require("ui/widget/pathchooser")

local dbutils = require("dbutils")
local db_location = DataStorage:getSettingsDir() .. "/bookstatistics.sqlite3"
local statistic_db_location = DataStorage:getSettingsDir() .. "/statistics.sqlite3"

local DEFAULT_CALENDAR_START_DAY_OF_WEEK = 2 -- Monday
local DEFAULT_YEARLY_BOOK_GOAL = 20








local BookStatistics = Widget:extend{
    name = "bookstatistics",
    is_doc_only = false,
    is_enabled = nil,
    data = nil, -- table
}


BookStatistics.default_settings = {
    is_enabled = true,
    calendar_start_day_of_week = DEFAULT_CALENDAR_START_DAY_OF_WEEK,
    color = false,
    yearly_book_goal = DEFAULT_YEARLY_BOOK_GOAL,
    ignored_folders = {}
}







function BookStatistics:onDispatcherRegisterActions()
    Dispatcher:registerAction("year_progress", {category="none", event="ShowYearProgress", title=_("Yearly progress"), general=true,})
    Dispatcher:registerAction("week_progress", {category="none", event="ShowWeekProgress", title=_("Weekly progress"), general=true,})
    Dispatcher:registerAction("finished_books_list", {category="none", event="ShowBookList", title=_("Finished books list"), general=true,})
    Dispatcher:registerAction("finished_books_list", {category="none", event="ShowBookListIgnored", title=_("Ignored books list"), general=true,})
end





function BookStatistics:init()

    self.is_doc = false
    self.is_doc_not_frozen = false -- freeze finished books statistics

    -- Placeholder until onReaderReady
    self.data = {
        title = "",
        authors = "N/A",
        pages = 0,
        path = ""
    }

    self.color = self:useColorRendering()
    self.settings = G_reader_settings:readSetting("bookstatistics", self.default_settings)
    dbutils.checkInitDatabase()
    self:updateMonthlyStats()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
end


-- Извлекаем данные из открытой книги

function BookStatistics:getBookData()
    self.data.title = self.ui.doc_props.display_title
    self.data.authors = self.ui.doc_props.authors or "N/A"
    self.data.pages = self.ui.doc_settings:readSetting("doc_pages")
    self.data.path = self.ui.doc_settings:readSetting("doc_path")
end







function BookStatistics:addToMainMenu(menu_items)

    local statistic_menu_items = {{
        text = _("Settings"),
        sub_item_table = self:genSettingsSubItemTable(),
    }}

    if self.document and not self.document.is_pic then
        table.insert(statistic_menu_items, {
            text = _("Current book settings"),
            sub_item_table = self:genCurrentBookSettingsSubItemTable(),
            separator = true,
        })
    end

    table.insert(statistic_menu_items, {
        text = _("Finished books"),
        keep_menu_open = true,
        callback = function()
            self:onShowBookList()
        end,
    })

    table.insert(statistic_menu_items, {
        text = _("Ignored books"),
        keep_menu_open = true,
        callback = function()
            self:onShowBookListIgnored()
        end,
    })

    table.insert(statistic_menu_items, {
        text = _("Yearly progress"),
        keep_menu_open = true,
        callback = function()
            self:onShowYearProgress()
        end,
    })


    table.insert(statistic_menu_items, {
        text = _("Weekly progress"),
        keep_menu_open = true,
        callback = function()
            self:onShowWeekProgress()
        end,
    })

    
    menu_items.bookstatistics = {
        text = _("Book statistics"),
        sorting_hint = "tools",
        sub_item_table = statistic_menu_items,
    }
end




function BookStatistics:onShowYearProgress()
    if self.ui.doc_settings ~= nil then
        self.ui.doc_settings:flush()
    end
    local year = tonumber(os.date("%Y", os.time()))
    UIManager:show(YearProgress:new{
        year = year,
        ignored_folders = self.settings.ignored_folders
    })
end


function BookStatistics:onShowWeekProgress()
    if self.ui.doc_settings ~= nil then
        self.ui.doc_settings:flush()
    end

    UIManager:show(WeekProgress:new{
        week_diff = 0
    })
end






function BookStatistics:genSettingsSubItemTable()
    local sub_item_table = {
        {
            text_func = function()
                local year = tonumber(os.date("%Y", os.time()))
                local goal = tonumber(dbutils.getYearlyGoal(year))
                return _("Set the goal for this year: ") .. T(N_("1 book", "%1 books", goal), goal)
            end,
            callback = function(touchmenu_instance)
                local year = tonumber(os.date("%Y", os.time()))
                local goal = tonumber(dbutils.getYearlyGoal(year))
                local SpinWidget = require("ui/widget/spinwidget")
                UIManager:show(SpinWidget:new{
                    value = goal,
                    value_min = 1,
                    value_max = 300,
                    default_value  = DEFAULT_YEARLY_BOOK_GOAL,
                    ok_text = _("Set"),
                    title_text =  _("Yearly goal"),
                    info_text = _("Set how many books you want to read this year."),
                    callback = function(spin)
                        goal = spin.value
                        dbutils.setYearlyGoal(year, goal)
                        touchmenu_instance:updateItems()
                    end,
                })
            end,
            keep_menu_open = true,
        }
    }

    table.insert(sub_item_table, {
        text = _("Update monthly pages statistics"),
        keep_menu_open = true,
        callback = function()
            self:rewriteMonthlyStats()
        end,
        separator = false,
    })


    table.insert(sub_item_table, {
        text = _("Update finished books paths"),
        keep_menu_open = true,
        callback = function()
            self:updateBookPaths()
        end,
        separator = false,
    })


    table.insert(sub_item_table, {
        text = _("Ignored folders"),
        sub_item_table = self:genIgnoredFoldersSubItemTable(),
    })

    return sub_item_table
end













function BookStatistics:genIgnoredFoldersSubItemTable()
    local sub_item_table = {}

    self.settings = G_reader_settings:readSetting("bookstatistics", self.default_settings)

    if self.settings.ignored_folders == nil then self.settings.ignored_folders = {} end

    for i, folder in pairs(self.settings.ignored_folders) do
        table.insert(sub_item_table, {
            text = folder,
            keep_menu_open = true,
            callback = function(touchmenu_instance)

                local item_table = touchmenu_instance.item_table

                for index, val in pairs(item_table) do
                    if val.text == folder then
            
                        table.remove(touchmenu_instance.item_table, index)
                        touchmenu_instance:updateItems()
                        break
                    end
                end


                



                for index, val in pairs(self.settings.ignored_folders) do
                    if val == folder then
                        self.settings.ignored_folders[index] = nil
                        break
                    end
                end 


                -- Перенумеровать индексы
                local fixed_table = {}
                local ind = 1
                for k, v in pairs(self.settings.ignored_folders) do
                    if v then
                        fixed_table[ind] = v
                        ind = ind + 1
                    end
                end

                self.settings.ignored_folders = {}
                for i, v in ipairs(fixed_table) do
                    self.settings.ignored_folders[i] = v
                end

                G_reader_settings:saveSetting("bookstatistics", self.settings)


                

               

            end,
            separator = false,
        })
    end


    table.insert(sub_item_table, 1, {
        text = _("Add ignored folder"),
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            self:addIgnoredFolder(touchmenu_instance)
        end,
        separator = true,
    })

    return sub_item_table
end




function BookStatistics:addIgnoredFolder(touchmenu_instance)

    local default_dir = Device.home_dir or lfs.currentdir()
    if Device:isCervantes() then 
        default_dir =  "/mnt"
    elseif Device:isKobo() then
        default_dir =  "/mnt/onboard"
    elseif Device:isEmulator() then
        default_dir = lfs.currentdir()
    end

    local title_header = _("Select this folder")
    local current_path = default_dir
    local default_path = nil
    local caller_callback = function(path)


        local path_exists = false
        for i, v in pairs(self.settings.ignored_folders) do
            if v == path then
                path_exists = true
            end
        end

        if path_exists == false then
            table.insert(self.settings.ignored_folders, path)
            G_reader_settings:saveSetting("bookstatistics", self.settings)
            local item_table = touchmenu_instance.item_table
            local idx = #item_table + 1

            table.insert(touchmenu_instance.item_table, {
                text = path,
                keep_menu_open = true,
                callback = function(touchmenu_instance)


                    local item_table = touchmenu_instance.item_table
    
                    for index, val in pairs(item_table) do
                        if val.text == path then
                            table.remove(touchmenu_instance.item_table, index)
                            touchmenu_instance:updateItems()
                            break
                        end
                    end




                    




                    for index, val in pairs(self.settings.ignored_folders) do
                        if val == path then
                            self.settings.ignored_folders[index] = nil
                            break
                        end
                    end 

                    -- Перенумеровать индексы
                    local fixed_table = {}
                    local ind = 1
                    for k, v in pairs(self.settings.ignored_folders) do
                        if v then
                            fixed_table[ind] = v
                            ind = ind + 1
                        end
                    end

                    self.settings.ignored_folders = {}
                    for i, v in ipairs(fixed_table) do
                        self.settings.ignored_folders[i] = v
                    end

                    G_reader_settings:saveSetting("bookstatistics", self.settings)



                



    
                    



                end,
                separator = false,
            })
            touchmenu_instance:updateItems()
        end


        


        
    end

    
    local path_chooser = PathChooser:new{
        path = default_dir,
        onConfirm = function(new_path)
            caller_callback(new_path)
        end,
    }
    UIManager:show(path_chooser)




end


function BookStatistics:genCurrentBookSettingsSubItemTable()

    local sub_item_table = {}

    if self.document then
        self:getBookData()
        local numOfSessions = dbutils.getNumOfSessions(self.data)
        local isIgnored = dbutils.getIgnoreMark(self.data)
        
        table.insert(sub_item_table, {
            text = _("Don't count this book in finished books statistic"),
            checked_func = function() return dbutils.getIgnoreMark(self.data) == 1 end,
            keep_menu_open = true,
            callback = function()
                dbutils.toggleIgnoreMark(dbutils.getIgnoreMark(self.data), self.data)
            end,
            enabled_func = function() return dbutils.bookInCompletedHistory(self.data) == true end,
            separator = false,
        })

        

        table.insert(sub_item_table, {
            text = _("Set finished date"),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local now_t = os.date("*t")
                local curr_year = now_t.year
                local curr_month = now_t.month
                local curr_day = now_t.day
                local DateTimeWidget = require("ui/widget/datetimewidget")
                local date_widget = DateTimeWidget:new{
                    year = curr_year,
                    year_min = 2000,
                    year_max = curr_year,
                    month = curr_month,
                    day = curr_day,
                    ok_text = _("Set date"),
                    title_text = _("Set date"),
                    info_text = _("Date is in years, months and days."),
                    callback = function(time)
                        local timestamp = os.time{year=time.year, month=time.month, day=time.day, hour=0, min=0 }
                        dbutils.setBookCompletionDate(timestamp, self.data)
                        self:setBookRead()
                        touchmenu_instance:updateItems()
                    end
                }
                UIManager:show(date_widget)
            end,
            enabled_func = function()
                return self.data.title
            end,
        })


        table.insert(sub_item_table, {
            text = _("Delete finished date"),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                UIManager:show(ConfirmBox:new{
                    text = _("Delete finished date"),
                    cancel_text = _("Cancel"),
                    cancel_callback = function()
                        return
                    end,
                    ok_text = _("Delete"),
                    ok_callback = function()
                        dbutils.deleteLastCompletionMark(self.data)
                        self:setBookUnread()
                        touchmenu_instance:updateItems()
                    end
                }) 
            end,


            enabled_func = function() return dbutils.bookInCompletedHistory(self.data) == true end,
            separator = false,
        })

        


        table.insert(sub_item_table, {
            text = _("Reread the book again"),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                UIManager:show(ConfirmBox:new{
                    text = _("Do you want to start a new reading session for this book? This would allow it to be counted in the finished books statistics again."),
                    cancel_text = _("Cancel"),
                    cancel_callback = function()
                        return
                    end,
                    ok_text = _("Reread"),
                    ok_callback = function()
                        self:addNewBookReading(self.data)
                        self:setBookUnread()
                        --book_completed = false
                        numOfSessions = numOfSessions + 1
                        touchmenu_instance:updateItems()
                    end
                }) 
            end,
            enabled_func = function()
                return dbutils.bookInCompletedHistory(self.data) == true
            end,
            separator = false,
        })
        

        table.insert(sub_item_table, {
            text = _("Cancel rereading the book"),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                UIManager:show(ConfirmBox:new{
                    text = _("Do you want to delete the last reading session for this book? The book will not be allowed to be counted in finished books statistics again."),
                    cancel_text = _("Cancel"),
                    cancel_callback = function()
                        return
                    end,
                    ok_text = _("Set"),
                    ok_callback = function()
                        dbutils.removeLastBookReading(self.data)
                        numOfSessions = numOfSessions - 1
                        touchmenu_instance:updateItems()
                    end
                })
            end,
            enabled_func = function() return numOfSessions > 1 end,
            separator = true,
        })

        
       

    end

    return sub_item_table

    
end





function BookStatistics:useColorRendering()
    return Device:hasColorScreen() and (not G_reader_settings:has("color_rendering") or G_reader_settings:isTrue("color_rendering"))
end

function BookStatistics:onColorRenderingUpdate()
    self.color = self:useColorRendering()
end









-- Извленкаем данные о страницах и времени из плагина статистики и сохраняем данные за месяц, если они отсутствуют.
-- Мы хотим сохранить подсчитанные данные вместо того, чтобы считать их каждый раз заново, чтобы ускорить загрузку трекеров.

function BookStatistics:updateMonthlyStats()
    local now_t = os.date("*t")
    local current_year = now_t.year
    local current_month = now_t.month
    local prev_month = current_month - 1
    local prev_month_year = current_year
    if prev_month == 0 then
        prev_month = 12
        prev_month_year = current_year - 1
    end


    local current_month_start = os.time{year=current_year, month=current_month, day=1, hour=0, min=0 }

    -- Проверяем, есть ли запись за предыдущий месяц
    local last_existing = dbutils.checkLastExistingMonth()
    local last_existing_year = last_existing[1]
    local last_existing_month = last_existing[2]


    if last_existing_year == nil then
        -- Статистика пустая, нужно обновить всё
        --UIManager:show(InfoMessage:new{text = "Статистика пустая", timeout = 10 })
        local result_months = dbutils.getMonthStatisticsBeforeDate(current_month_start)
        if result_months ~= nil then
            dbutils.saveCalculatedMonthStats(result_months)
        end
    else
        
        if last_existing_month ~= prev_month or last_existing_year ~= prev_month_year then
            -- Нет статистики последнего месяца, нужно обновить частично

            local first_not_existing_year = last_existing_year
            local first_not_existing_month = last_existing_month + 1
            
            if first_not_existing_month == 13 then
                first_not_existing_month = 1
                first_not_existing_year = last_existing_year + 1
            end

            local first_not_existing_ts = os.time{year=tonumber(first_not_existing_year), month=tonumber(first_not_existing_month), day=1, hour=0, min=0 }
            local result_months = dbutils.getMonthStatisticsBetweenDates(first_not_existing_ts, current_month_start)
            if result_months ~= nil then
                dbutils.saveCalculatedMonthStats(result_months)
            end
            
        end
    end
end





-- Полностью перезаписываем данные о страницах и времени заново. 
-- Это делается только по команде в случае каких-то расхождений с плагином статистики.

function BookStatistics:rewriteMonthlyStats()
    local now_t = os.date("*t")
    local current_year = now_t.year
    local current_month = now_t.month
    local current_month_start = os.time{year=current_year, month=current_month, day=1, hour=0, min=0 }
    local result_months = dbutils.getMonthStatisticsBeforeDate(current_month_start)
    dbutils.clearMonthStatisticsDB()
    dbutils.saveCalculatedMonthStats(result_months)
end




-- Обновляем пути к книгам в базе данных, если они изменились.
-- Если книги уже нет на устройстве, путь не перезаписывается

function BookStatistics:updateBookPaths()
    local books = dbutils.getAllBookPaths()
    local ids = books[1]
    local titles = books[2]
    local authors = books[3]
    local paths = books[4]

    for i = 1, #ids do 
        local id = ids[i]
        local title = titles[i]
        local author = authors[i]
        local path = paths[i]

        if lfs.attributes(path, "mode") ~= "file" then
            local new_path = dbutils.getPathByTitleAndAuthors(title, author)
            if (new_path and new_path ~= path) then 
                dbutils.setBookPath(id, new_path)
            end
        end 
    end


    UIManager:show(InfoMessage:new{text =_("All paths updated"), timeout = 3 })

end





-- Выполняется при открытии книги

function BookStatistics:onReaderReady(config)
    UIManager:nextTick(function()
        if self.settings.is_enabled then
            self:getBookData()
            self.view.footer:maybeUpdateFooter()
        end
    end)
end
























function BookStatistics:setBookRead()
    local summary = self.ui.doc_settings:readSetting("summary")
    if summary == nil then
        summary = {status = "complete"}
    else
        summary.status = "complete"
    end
    self.ui.doc_settings:saveSetting("summary", summary)
    
end








function BookStatistics:setBookUnread(path)

    local doc_settings

    if path then
        doc_settings = DocSettings:open(path)
    else
        doc_settings = self.ui.doc_settings
    end



    local summary = doc_settings:readSetting("summary")
    if summary ~= nil then
        summary.status = "reading"
    end
    doc_settings:saveSetting("summary", summary)

end









-- Показать список книг


function BookStatistics:onShowBookList()

    local ignored_folders = self.settings.ignored_folders
    local columns = dbutils.getBookCompleteColumns(ignored_folders)
    local ignored = false
    self:generateBookList(columns, ignored)
end

function BookStatistics:onShowBookListIgnored()
    local ignored_folders = self.settings.ignored_folders
    local columns = dbutils.getBookCompleteColumnsIgnored(ignored_folders)
    local ignored = true
    self:generateBookList(columns, ignored)
end



function BookStatistics:updateBookList(ignored)
    if (ignored) then
        self:onShowBookList()
    else
        self:onShowBookList()
    end
end

function BookStatistics:generateBookList(columns, ignored)
    local month_kv

    local ids = columns[1]
    local read_counts = columns[2]
    local timestamps = columns[3]
    local ignored = columns[4]
    local titles = columns[5]
    local authors = columns[6]
    local paths = columns[7]
    local all_pages = columns[8]

    local years = {}


    function manageBook(book, year)

        local button_dialog = {}
        local numOfSessions = dbutils.getNumOfSessions(book)
        
        
        local buttons = {
            {{
                text = book["title"] .. " - " .. book["authors"],
                avoid_text_truncation = true,
                menu_style = true,
                callback = function() return end,
                hold_callback = function() return true end,
            }},
            {{
                text = book["path"],
                avoid_text_truncation = true,
                menu_style = true,
                callback = function()

                    local old_path = book["path"]
                    local id = book["id"]

                    local function editCallback(new_path)
                        dbutils.setBookPath(id, new_path)
                        UIManager:close(self.kv)
                        self:updateBookList(ignored)
                    end

                    local path_input
                    path_input = InputDialog:new{
                        title =  _("Edit saved book path"),
                        input = old_path,
                        buttons = {{
                            {
                                text = _("Cancel"),
                                id = "close",
                                callback = function()
                                    UIManager:close(path_input)
                                end,
                            },
                            {
                                text = _("Save"),
                                callback = function()
                                    local new_path = path_input:getInputText()
                                    if new_path == "" or new_path == old_path then return end
                                    UIManager:close(path_input)
                                    editCallback(new_path)
                                end,
                            },
                        }},
                    }
                    UIManager:show(path_input)
                    path_input:onShowKeyboard()




                    
                end,
                hold_callback = function() return true end,
            }},



        }

        local ignore_text = ""

        if book["ignore"] == 1 then
            ignore_text = "☑ " .. _("Don't count this book in finished books statistic")
        else
            ignore_text = "☐ " .. _("Don't count this book in finished books statistic")
        end

        table.insert(buttons, {{
            text = ignore_text,
            avoid_text_truncation = true,
            menu_style = true,
            callback = function() 
                dbutils.toggleIgnoreMark(book["ignore"], book)
                UIManager:close(button_dialog)
            end,
            hold_callback = function() return true end,
        }})



        local set_date_text = _("Set finished date")


        if numOfSessions > 1 then
            set_date_text = _("Set finished date for the ongoing session")

            table.insert(buttons, {{
                text = _("Set finished date for the selected session"),
                avoid_text_truncation = true,
                menu_style = true,
                callback = function() 
                    local now_t = os.date("*t")
                    local curr_year = now_t.year
                    local curr_month = now_t.month
                    local curr_day = now_t.day
                    local DateTimeWidget = require("ui/widget/datetimewidget")
                    local date_widget = DateTimeWidget:new{
                        year = curr_year,
                        year_min = 2000,
                        year_max = curr_year,
                        month = curr_month,
                        day = curr_day,
                        ok_text = _("Set date"),
                        title_text = _("Set date"),
                        info_text = _("Date is in years, months and days."),
                        callback = function(time)
                            local timestamp = os.time{year=time.year, month=time.month, day=time.day, hour=0, min=0 }
                            dbutils.updateCompletionDateForSelectedSession(timestamp, book)
                            year = os.date("%Y", timestamp)
                            UIManager:close(self.kv)
                            self:updateBookList(ignored)
                            onSelectYear(year)

                        end
                    }
                    UIManager:show(date_widget)
                    UIManager:close(button_dialog)
                end,
                hold_callback = function() return true end,
            }})
            
        end



        table.insert(buttons, {{
            text = set_date_text,
            avoid_text_truncation = true,
            menu_style = true,
            callback = function() 
                local now_t = os.date("*t")
                local curr_year = now_t.year
                local curr_month = now_t.month
                local curr_day = now_t.day
                local DateTimeWidget = require("ui/widget/datetimewidget")
                local date_widget = DateTimeWidget:new{
                    year = curr_year,
                    year_min = 2000,
                    year_max = curr_year,
                    month = curr_month,
                    day = curr_day,
                    ok_text = _("Set date"),
                    title_text = _("Set date"),
                    info_text = _("Date is in years, months and days."),
                    callback = function(time)
                        local timestamp = os.time{year=time.year, month=time.month, day=time.day, hour=0, min=0 }
                        dbutils.updateLastSessionCompletionDate(timestamp, book)
                        year = os.date("%Y", timestamp)
                        UIManager:close(self.kv)
                        self:updateBookList(ignored)
                        onSelectYear(year)

                    end
                }
                UIManager:show(date_widget)
                UIManager:close(button_dialog)
            end,
            hold_callback = function() return true end,
        }})


        



        table.insert(buttons, {{
            text = _("Delete finished date"),
            avoid_text_truncation = true,
            menu_style = true,
            callback = function()
                UIManager:show(ConfirmBox:new{
                    text = _("Delete finished date"),
                    cancel_text = _("Cancel"),
                    cancel_callback = function()
                        return
                    end,
                    ok_text = _("Delete"),
                    ok_callback = function()
                        dbutils.deleteLastCompletionMark(book)
                        self:setBookUnread(book.path)
                        UIManager:close(self.kv)
                        self:updateBookList(ignored)
                    end
                })
                UIManager:close(button_dialog)  
            end,
            hold_callback = function() return true end,
        }})




        table.insert(buttons, {{
            text = _("Reread the book again"),
            avoid_text_truncation = true,
            menu_style = true,
            callback = function() 
                UIManager:show(ConfirmBox:new{
                    text = _("Do you want to start a new reading session for this book? This would allow it to be counted in the finished books statistics again."),
                    cancel_text = _("Cancel"),
                    cancel_callback = function()
                        return
                    end,
                    ok_text = _("Reread"),
                    ok_callback = function()
                        self:addNewBookReading(book)
                        self:setBookUnread(book.path)
                        numOfSessions = numOfSessions + 1
                    end
                }) 
                UIManager:close(button_dialog)
            end,
            hold_callback = function() return true end,
        }})


        if numOfSessions > 1 then
            table.insert(buttons, {{
                text = _("Cancel rereading the book"),
                avoid_text_truncation = true,
                menu_style = true,
                callback = function() 
                    UIManager:show(ConfirmBox:new{
                        text = _("Do you want to delete the last reading session for this book? The book will not be allowed to be counted in finished books statistics again."),
                        cancel_text = _("Cancel"),
                        cancel_callback = function()
                            return
                        end,
                        ok_text = _("Set"),
                        ok_callback = function()
                            dbutils.removeLastBookReading(book)
                            --numOfSessions = numOfSessions - 1
                            UIManager:close(self.kv)
                            self:updateBookList(ignored)
                        end
                    })
                    UIManager:close(button_dialog)
                end,
                hold_callback = function() return true end,
            }})
        end



        

        
        

        button_dialog = ButtonDialog:new{
            buttons = buttons,
        }
        UIManager:show(button_dialog)
    end



    function getBookPairs(year)

        local books = years[year]["books"]

        local books_sort = {}
        for key, val in pairs(books) do
            table.insert(books_sort, val)
        end

        table.sort(books_sort, function(a, b) 
            return a["ts"] > b["ts"]
        end)




        local book_pairs = {}

        for i, book_values in ipairs(books_sort) do
            local book_row = { 
                book_values["title"],
                book_values["date"],
                callback = function()
                    manageBook(book_values, year)
                end
            }
            table.insert(book_pairs, book_row)
        end
        return book_pairs
    end





    function onSelectYear(year)

        local book_pairs = getBookPairs(year)
        local kv = self.kv
        UIManager:close(self.kv)
        self.kv = KeyValuePage:new{
            title = year,
            middle_padding = 20,
            kv_pairs = book_pairs,
            callback_return = function()
                UIManager:show(kv)
                self.kv = kv
            end,
            close_callback = function() self.kv = nil end, -- clean stack
        }


        UIManager:show(self.kv)
    end



    function getYearPairs()
        
        local years_sort = {}
        for key,_ in pairs(years) do
            table.insert(years_sort, key)
        end

        table.sort(years_sort, function(a, b) return a > b end)

        local year_pairs = {}

        for i, year in ipairs(years_sort) do
            local year_values = years[year]

            local year_row = { 
                year,
                T(N_("1 book", "%1 books", year_values["books_count"]), year_values["books_count"]),
                callback = function()
                    onSelectYear(year)
                end
            }
            table.insert(year_pairs, year_row)
        end
        return year_pairs
    end


    for i = 1, #ids do 
        local id = ids[i]
        local ts_string = timestamps[i]
        local timestamp = tonumber(ts_string)
        local year = os.date("%Y", timestamp)
        local month = os.date("%m", timestamp)
        local month_string = datetime.longMonthTranslation[os.date("%B", timestamp)]
        local datestring = os.date("%Y-%m-%d", timestamp)


        local book_data = {
            ["id"] = id,
            ["title"] = titles[i],
            ["authors"] = authors[i],
            ["date"] = datestring,
            ["path"] = paths[i],
            ["ignore"] = ignored[i],
            ["ts"] = timestamp,
            ["pages"] = all_pages[i],
            ["read_count"] = read_counts[i]
        }
        
        if years[year] == nil then
            years[year] = {
                ["books_count"] = 1,
                ["books"] = {
                    [id] = book_data
                }
            }
        else
            years[year]["books_count"] = years[year]["books_count"] + 1
            years[year]["books"][id] = book_data
        end 
    end


    
    

    local year_pairs = getYearPairs()





   

    if #year_pairs > 0 then
        self.kv = KeyValuePage:new{
            title = _("Finished books list"),
            return_button = true,
            kv_pairs = year_pairs
        }
        UIManager:show(self.kv)
    else
        UIManager:show(InfoMessage:new{text =_("No finished books"), timeout = 3 })
    end
    
    
 







end





































-- Патчим существующие методы отметки книг, чтобы они вызывали нашу функцию для сохранения даты завершения

-- При отметке прочтения из окна статуса книги
BookStatusWidget.onChangeBookStatus_orig = BookStatusWidget.onChangeBookStatus

BookStatusWidget.onChangeBookStatus = function(self, option_name, option_value)
    self:onChangeBookStatus_orig(option_name, option_value)

    local data = {
        title = self.ui.doc_props.display_title,
        authors = self.ui.doc_props.authors or "N/A",
        path = self.ui.doc_settings:readSetting("doc_path"),
        pages = self.ui.doc_settings:readSetting("doc_pages")
    }

    if option_name[option_value] == "complete" then
        dbutils.onBookMarkedAsComplete(data)
    end
end


-- При отметке прочтения при завершении книги
ReaderStatus.markBook_orig = ReaderStatus.markBook

ReaderStatus.markBook = function(self, mark_read)
    self:markBook_orig(mark_read)

    local data = {
        title = self.ui.doc_props.display_title,
        authors = self.ui.doc_props.authors or "N/A",
        path = self.ui.doc_settings:readSetting("doc_path"),
        pages = self.ui.doc_settings:readSetting("doc_pages")
    }

    local summary = self.ui.doc_settings:readSetting("summary")
    if summary.status == "complete" then
        dbutils.onBookMarkedAsComplete(data)
    end
end


-- При отметке прочтения из меню в файловом менеджере

filemanagerutil.saveSummary_orig = filemanagerutil.saveSummary

filemanagerutil.saveSummary = function(doc_settings_or_file, summary)
    doc_settings_or_file = filemanagerutil.saveSummary_orig(doc_settings_or_file, summary)

    local doc_props = doc_settings_or_file.data.doc_props or doc_settings_or_file:readSetting("doc_props")
    local path = doc_settings_or_file:readSetting("doc_path")

    if doc_props == nil and path then
        doc_props = dbutils.getUnopenedBookData(path)
    end

    local pages = doc_settings_or_file:readSetting("doc_pages")
    if pages == nil then pages = 0 end

    if doc_props then
        local data = {
            title = doc_props.title or "Unknown",
            authors = doc_props.authors or "N/A",
            path = path,
            pages = pages
        }

        if summary.status == "complete" then
            dbutils.onBookMarkedAsComplete(data)
        end

    end

    return doc_settings_or_file
end




return BookStatistics



