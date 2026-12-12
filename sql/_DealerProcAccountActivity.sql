SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO
/*
	GÜVENLİK İNCELEMESİ - _DealerProcAccountActivity

	Durum: Prosedür daha önce SQL injection'a karşı büyük ölçüde düzeltilmiş. Kullanıcı girdisi taşıyan tüm
	değerler sp_executesql parametresi olarak gidiyor; @DBName harf/rakam/alt çizgi + DB_ID ile doğrulanıp
	QUOTENAME ile ekleniyor. SQL metnine eklenen diğer parçalar (@YilFiltresi, @Prova, @RowStartIndex,
	@RowEndIndex) sabit metin veya INT olduğu için injection riski YOK.

	Bu incelemede yapılan değişiklik:
	1) TranType 1: Fatura no çiftleme döngüsünde sonsuz döngü (DoS) düzeltildi (detayı blokta).
	2) Mevcut çift tire yorumları blok yorum formatına çevrildi (işleve etkisi yok).

	Dönen sütunlar, result set yapısı ve iş mantığı DEĞİŞTİRİLMEDİ.
*/
ALTER PROCEDURE [dbo].[_DealerProcAccountActivity] @DBName SYSNAME
	,@TranType INT = NULL
	,@CustomerID UNIQUEIDENTIFIER = NULL
	,@CurrencyID INT = 0
	,@RecordTypeID INT = 0
	,@InvoiceNo NVARCHAR(250) = ''
	,@Alacak DECIMAL(18, 2) = NULL
	,@Borc DECIMAL(18, 2) = NULL
	,@ExchangePrice DECIMAL(18, 4) = 1
	,@PosManagementID INT = 0	/* KULLANILMIYOR */
	,@InvoiceOrderID INT = 0
	,@StartDate DATETIME = NULL
	,@EndDate DATETIME = NULL
	,@CreateDate NVARCHAR(50) = NULL
	,@PaymentMethod INT = 0
	,@ID INT = 0
	,@CreditCardHolder NVARCHAR(100) = ''
	,@CreditCardNumber NVARCHAR(100) = ''	/* GÜVENLİK (PCI-DSS): TranType 333'te kart numarası LIKE ile aranıyor; Payment tablosunda tam kart numarası saklanıyorsa bu PCI-DSS ihlalidir, maskeli tutulmalı. */
	,@ExpiryPeriod INT = 0
	,@RowDescription NVARCHAR(100) = ''
	,@CurrencyChangeID INT = 0
	,@NoDetail INT = 0
	,/* 0 default yaptım eğer panelden gelirse 1 kayıt edicek */
	@BankID NVARCHAR(100) = ''
	,@CompanyID INT = 0
	,@ActivityID INT = 0	/* KULLANILMIYOR */
	,@CHExpiryDate DATETIME = NULL	/* KULLANILMIYOR */
	,@PaymentID INT = 0	/* KULLANILMIYOR */
	,@LanguageCode VARCHAR(3) = 'TR'
	,@Year NVARCHAR(5) = '2019'
	,@UserAccountID UNIQUEIDENTIFIER = NULL
	,@ListAllSums INT = NULL
	,@GetPaymentPeriod INT = NULL	/* KULLANILMIYOR */
	,@UseCurrencyType NVARCHAR(5) = 'true'	/* KULLANILMIYOR */
	,@CurrencyPriceType NVARCHAR(5) = '1'	/* KULLANILMIYOR */
	,@Page INT = 0
	,@IsDBS INT = 0
	,@NotUseInstallment INT = NULL OUTPUT	/* KULLANILMIYOR: OUTPUT parametresi hiçbir yerde set edilmiyor, her zaman NULL döner (TranType 511 sonucu SELECT ile dönüyor). */
	,@RowStartIndex INT = 1
	,@RowEndIndex INT = 20
	,@PosManagementRatioID INT = 0
	,@ParameterOrder BIGINT = NULL
	,@ParameterMenu BIGINT = NULL
	,@RealizedInvoice INT = 0
	,@OtherActivity INT = 0
AS
DECLARE @SQL NVARCHAR(MAX)
DECLARE @SQLLog NVARCHAR(MAX) = ''
DECLARE @SQL1 NVARCHAR(MAX)
DECLARE @DB NVARCHAR(200)
/*Upworks db artlastik'de olmadığı için Multiyear direk 1 set ediliyor*/
DECLARE @Multiyear INT = 1
DECLARE @retval1 INT
DECLARE @retval2 INT
DECLARE @ParamSql NVARCHAR(max) = ''
DECLARE @Prova NVARCHAR(max) = ''

/* =====================================================================================
   [SQLi] GİRDİ DOĞRULAMA
   - @DBName: harf/rakam/alt çizgi + sunucuda mevcut olmalı; tablo adı olarak yalnızca QUOTENAME ile,
     değer olarak (ServiceDBName, PaymentLog.DBName) parametre ile kullanılır.
   - @BankID (NVARCHAR) eskiden "Payment.BankID= <BankID>" olarak tırnaksız ekleniyordu; artık INT.
   - @InvoiceNo, @RowDescription, @CreditCardHolder, @CreditCardNumber, @CreateDate, @LanguageCode
     hiçbir yerde SQL metnine eklenmez; sp_executesql parametresi olarak gider.
   ===================================================================================== */
/* NOT: Bu kontrol '-', '.' veya boşluk içeren veritabanı adlarını reddeder (bilinçli ve güvenli bir kısıt). */
IF @DBName IS NULL OR @DBName = N''
   OR @DBName COLLATE Latin1_General_BIN LIKE N'%[^A-Za-z0-9_]%'
   OR DB_ID(@DBName) IS NULL
BEGIN
	RAISERROR(N'Invalid parameter: DBName', 16, 1);
	RETURN;
END

DECLARE @QDB NVARCHAR(260) = QUOTENAME(@DBName)

DECLARE @BankIDInt INT =
	CASE WHEN NULLIF(LTRIM(RTRIM(@BankID)), N'') IS NULL THEN NULL
	     ELSE TRY_CAST(LTRIM(RTRIM(@BankID)) AS INT) END

IF NULLIF(LTRIM(RTRIM(@BankID)), N'') IS NOT NULL AND @BankIDInt IS NULL
BEGIN
	RAISERROR(N'Invalid parameter: BankID', 16, 1);
	RETURN;
END

/* MultiYear sorgusu (UpworkShopproMainV2a) için ortak, parametreli metin */
DECLARE @MultiYearSql NVARCHAR(MAX) = N'
SELECT TOP 1 @MultiYear = MemberParameter.MultiYear
FROM UpworkShopproMainV2a.dbo.MemberParameter
INNER JOIN UpworkShopproMainV2a.dbo.Member ON Member.ID = MemberParameter.MemberID
WHERE Member.ServiceDBName = @pDBName'
DECLARE @MultiYearSqlActive NVARCHAR(MAX) = @MultiYearSql + N' AND ISNULL(Member.Passive,0) <> 1'
/* ========================== [SQLi] GİRDİ DOĞRULAMA SONU ========================== */


/* GEREKSİZ: @DB set ediliyor ama hiçbir yerde kullanılmıyor. */
SET @DB = (SELECT db_name())

/* NOT: master.dbo.sysdatabases eski (deprecated) bir görünümdür, sys.databases önerilir. İşleve etkisi yok, değiştirilmedi. */


/*
	TRANTYPE 1: Cari hesaba ödeme (tahsilat) kaydı.
	PosManagementRatio'dan POS komisyon oranı ve POS firması alınır, @Alacak komisyondan arındırılır.
	DealerAccountActivity'ye müşteri adına Alacak kaydı eklenir; POS firması tanımlıysa ikinci bir karşı kayıt
	("P" + fatura no, Borc/Alacak ters) POS firmasına yazılır. 'b2bmollaoglu' ve 'work1' için ayrıca
	_shopProMain.dbo.PaymentLog'a log atılır.

	GÜVENLİK NOTLARI (DEĞİŞTİRİLMEDİ):
	- @CompanyID ile @CustomerID arasında ilişki kontrolü yok; çağıran uygulama CompanyID'yi kullanıcıdan
	  alıyorsa başka bir firmanın carisine ödeme yazılabilir (IDOR). Uygulama tarafında doğrulanmalı veya
	  CompanyID, Customer tablosundan okunmalı.
	- Fatura no tekrar kontrolü (WHILE EXISTS) ile INSERT arasında kilit yok; aynı anda gelen iki istek aynı
	  numarayı yazabilir. Kesin çözüm InvoiceNo üzerinde UNIQUE index'tir.
	- @PosRatio INT tanımlı; Ratio ondalıklıysa (ör. 2.5) küsurat kesilir.
*/
IF @TranType = 1
BEGIN
	DECLARE @PosCompanyID INT
	DECLARE @PosRatio INT

	SET @ParamSql = N'USE ' + @QDB + N';
	select @PosCompanyID=CompanyID from PosManagement where ID=(select top 1 PosManagementID from PosmanagementRatio where ID=@pPosManagementRatioID)
	select @PosRatio=Ratio from PosmanagementRatio where ID=@pPosManagementRatioID'

	EXEC sp_executesql @ParamSql
		,N'@pPosManagementRatioID INT, @PosCompanyID int OUTPUT, @PosRatio int OUTPUT'
		,@pPosManagementRatioID = @PosManagementRatioID
		,@PosCompanyID = @retval1 OUTPUT
		,@PosRatio = @retval2 OUTPUT

	SET @PosCompanyID = isnull(@retval1, 0);
	SET @PosRatio = isnull(@retval2, 0);
	SET @Alacak = @Alacak / (1 + (@PosRatio / 100.0))

	/* [SQLi] Fatura no ve satır açıklaması parametre olarak gider */
	SET @SQL = N'USE ' + @QDB + N';
	declare @CompanyID int = @pCompanyID
	declare @tempExpiryPeriod int
	'

	IF (isnull(@ExpiryPeriod, 0) = 0)
		SET @SQL += N'
	select @tempExpiryPeriod=Company.ExpiryPeriod from Company
	inner join Customer on Customer.CompanyID=Company.CompanyID
	where Customer.CustomerID=@pCustomerID
	'
	ELSE
		SET @SQL += N'
	select @tempExpiryPeriod=@pExpiryPeriod
	'

	/*
		DÜZELTME (Sonsuz döngü / DoS):
		@invoiceNoEx NVARCHAR(100) iken @pInvoiceNo 250 karaktere kadar gelebiliyor. Fatura no 96 karakterden
		uzunsa eklenen 4 haneli ek, 100 karaktere kesilirken kayboluyordu; bu numara tabloda varsa WHILE hiç
		bitmiyordu (test ile doğrulandı: 100.000 turda çıkamadı). Artık ek, numaranın ilk 96 karakterine ekleniyor.
		96 karakter ve altındaki fatura numaraları için davranış birebir aynı.
	*/
	SET @SQL += N'
	/*ferit ekledi çiftlemeyi önlemek için*/
	declare @invoiceNoEx nvarchar(100)
	SET @invoiceNoEx = @pInvoiceNo

	WHILE EXISTS (SELECT 1 FROM dbo.DealerAccountActivity WHERE InvoiceNo = @invoiceNoEx)
	BEGIN
		SET @invoiceNoEx = LEFT(@pInvoiceNo, 96) + RIGHT(''0000'' + CAST(ABS(CHECKSUM(NEWID())) % 10000 AS VARCHAR), 4)
	END

	INSERT INTO ' + @QDB + N'.dbo.DealerAccountActivity
		(CreateDate, CustomerID,CurrencyID,RecordTypeID,InvoiceNo,Alacak,Borc, PaymentMethod,Deleted,ExpiryPeriod,ExchangePrice,CurrencyChangedID,NoDetail,InvoiceOrderID,RowDescription,CompanyID)
	VALUES (getdate(), @pCustomerID, @pCurrencyID, (select Top 1 ID from DealerRecordType where RecordType=-1), @invoiceNoEx,
		@pAlacak, @pBorc, @pPaymentMethod, 0, @tempExpiryPeriod, @pExchangePrice, @pCurrencyChangeID, @pNoDetail, @pInvoiceOrderID,
		ISNULL(@pRowDescription, N''''), @CompanyID)
	'

	IF Isnull(@PosCompanyID, 0) <> 0
		SET @SQL += N'
	INSERT INTO ' + @QDB + N'.dbo.DealerAccountActivity
		(CreateDate, CustomerID,CurrencyID,RecordTypeID,InvoiceNo,Borc,Alacak, PaymentMethod,Deleted,ExpiryPeriod,ExchangePrice,CurrencyChangedID,NoDetail,InvoiceOrderID,RowDescription,CompanyID)
	VALUES (getdate(), @pCustomerID, @pCurrencyID, (select Top 1 ID from DealerRecordType where RecordType=-1), N''P'' + @invoiceNoEx,
		@pAlacak, @pBorc, @pPaymentMethod, 0, @tempExpiryPeriod, @pExchangePrice, @pCurrencyChangeID, @pNoDetail, @pInvoiceOrderID,
		NULL, @pPosCompanyID)
	'

	DECLARE @T1Params NVARCHAR(MAX) = N'@pDBName SYSNAME, @pCompanyID INT, @pCustomerID UNIQUEIDENTIFIER, @pExpiryPeriod INT,
		@pInvoiceNo NVARCHAR(250), @pCurrencyID INT, @pAlacak DECIMAL(18,2), @pBorc DECIMAL(18,2), @pPaymentMethod INT,
		@pExchangePrice DECIMAL(18,4), @pCurrencyChangeID INT, @pNoDetail INT, @pInvoiceOrderID INT,
		@pRowDescription NVARCHAR(100), @pPosCompanyID INT'

	IF @DBName = 'b2bmollaoglu' or @DBName = 'work1'
	BEGIN
		/* [SQLi] Log kaydı da parametreli */
		SET @SQLLog = N'
		INSERT INTO _shopProMain.dbo.PaymentLog
			(LogDate, DBName, CustomerID, CurrencyID, RecordTypeID, InvoiceNo, Alacak, Borc, PaymentMethod, ExpiryPeriod,
			 ExchangePrice, CurrencyChangedID, NoDetail, InvoiceOrderID, RowDescription, CompanyID, Type)
		VALUES
			(getdate(), @pDBName, @pCustomerID, @pCurrencyID,
			 (select Top 1 ID from ' + @QDB + N'.dbo.DealerRecordType where RecordType=-1),
			 ISNULL(@pInvoiceNo, N''null''), @pAlacak, @pBorc, @pPaymentMethod, @pExpiryPeriod,
			 @pExchangePrice, @pCurrencyChangeID, @pNoDetail, @pInvoiceOrderID, ISNULL(@pRowDescription, N''null''), @pCompanyID,
			 N''company için ödeme'')
		'

		/* Not: eski kodda bu ikinci log PosCompanyID olmasa da her zaman yazılıyordu ve */
		/* Alacak/Borc değerleri yer değiştirilerek kaydediliyordu; ikisi de aynen korundu. */
		SET @SQLLog += N'
		INSERT INTO _shopProMain.dbo.PaymentLog
			(LogDate, DBName, CustomerID, CurrencyID, RecordTypeID, InvoiceNo, Alacak, Borc, PaymentMethod, ExpiryPeriod,
			 ExchangePrice, CurrencyChangedID, NoDetail, InvoiceOrderID, RowDescription, CompanyID, PosCompanyID, Type)
		VALUES
			(getdate(), @pDBName, @pCustomerID, @pCurrencyID,
			 (select Top 1 ID from ' + @QDB + N'.dbo.DealerRecordType where RecordType=-1),
			 ISNULL(@pInvoiceNo, N''null''), @pBorc, @pAlacak, @pPaymentMethod, @pExpiryPeriod,
			 @pExchangePrice, @pCurrencyChangeID, @pNoDetail, @pInvoiceOrderID, ISNULL(@pRowDescription, N''null''), @pCompanyID,
			 @pPosCompanyID, N''pos company için ödeme'')
		'

		EXEC sp_executesql @SQLLog, @T1Params
			,@pDBName = @DBName, @pCompanyID = @CompanyID, @pCustomerID = @CustomerID, @pExpiryPeriod = @ExpiryPeriod
			,@pInvoiceNo = @InvoiceNo, @pCurrencyID = @CurrencyID, @pAlacak = @Alacak, @pBorc = @Borc, @pPaymentMethod = @PaymentMethod
			,@pExchangePrice = @ExchangePrice, @pCurrencyChangeID = @CurrencyChangeID, @pNoDetail = @NoDetail, @pInvoiceOrderID = @InvoiceOrderID
			,@pRowDescription = @RowDescription, @pPosCompanyID = @PosCompanyID
	END

	EXEC sp_executesql @SQL, @T1Params
		,@pDBName = @DBName, @pCompanyID = @CompanyID, @pCustomerID = @CustomerID, @pExpiryPeriod = @ExpiryPeriod
		,@pInvoiceNo = @InvoiceNo, @pCurrencyID = @CurrencyID, @pAlacak = @Alacak, @pBorc = @Borc, @pPaymentMethod = @PaymentMethod
		,@pExchangePrice = @ExchangePrice, @pCurrencyChangeID = @CurrencyChangeID, @pNoDetail = @NoDetail, @pInvoiceOrderID = @InvoiceOrderID
		,@pRowDescription = @RowDescription, @pPosCompanyID = @PosCompanyID
		/* SELECT @SQL */
END


/*
	TRANTYPE 51: Valör / açık fatura listesi (FIFO).
	Firmanın seçilen dövizdeki toplam Alacak'ı borç kayıtlarına vade sırasıyla (FIFO) dağıtılır.
	@RealizedInvoice = 0 ise kapanmamış (açık) borçlar, <> 0 ise kapanmış borçlar listelenir.
	Result set 1: satırlar (Bakiye, CreateDate, InvoiceNo, ExpiryDate, ExtraExpiryDate, CurrencyToken, CurrencyCode, DealerRecordType, RowValor)
	Result set 2: ortalama ödeme vadesi (gün)
	Result set 3: carinin kullandığı dövizler
	Result set 4: firmanın ek vade günü
	NOT: DROP TABLE IF EXISTS SQL Server 2016+ gerektirir.
*/
IF @Trantype = 51
BEGIN
	/* Bu blok zaten parametreliydi; yalnızca @DBName doğrulaması (yukarıda) eklendi. */
	SET @CurrencyChangeID = IIF(ISNULL(@CurrencyChangeID, 0) = 0, 1, @CurrencyChangeID)

	/* GEREKSİZ: @RowStartIndex hesaplanıyor ama bu blokta sayfalama yok, hiç kullanılmıyor. */
	IF @Page <> 0 AND @Page <> 1
		SET @RowStartIndex = @RowEndIndex * @Page - 19

	IF EXISTS (SELECT 1 FROM master.dbo.sysdatabases WHERE name = 'UpworkShopproMainV2a')
	BEGIN
		EXEC sp_executesql @MultiYearSql
			,N'@pDBName SYSNAME, @MultiYear INT OUTPUT'
			,@pDBName = @DBName
			,@MultiYear = @retval1 OUTPUT
	END

	SET @MultiYear = ISNULL(@retval1, 1);

	IF @DBName = 'b2bwindoform'
		SET @MultiYear = 1

	DECLARE @YilFiltresi NVARCHAR(200) = IIF(@MultiYear = 0, N' AND YEAR(dea.CreateDate) = YEAR(GETDATE()) ', N'')

	SET @SQL = N'USE ' + @QDB + N';

	DECLARE @ToplamAlacak DECIMAL(18, 2) = (
		SELECT ISNULL(SUM(dea.Alacak), 0)
		FROM DealerAccountActivity AS dea
		WHERE dea.CompanyID = @pCompanyID
			AND dea.CurrencyID = @pCurrencyID
			AND dea.Deleted = 0' + @YilFiltresi + N'
	);

	WITH Borclar AS (
		/* Filtresiz: carinin bu dövizdeki tüm borç kayıtları */
		SELECT dea.ID
			,dea.CreateDate
			,CASE
			WHEN InvoiceNo IS NOT NULL
			 AND CHARINDEX(''_'', InvoiceNo) > 0
			 AND CHARINDEX(''_'', InvoiceNo, CHARINDEX(''_'', InvoiceNo) + 1) > 0
			THEN
				SUBSTRING(
					InvoiceNo,
					CHARINDEX(''_'', InvoiceNo) + 1,
					CHARINDEX(''_'', InvoiceNo, CHARINDEX(''_'', InvoiceNo) + 1)
						- CHARINDEX(''_'', InvoiceNo) - 1
				)
			ELSE InvoiceNo
		END AS InvoiceNo
			,ISNULL(dea.ExpiryDate, dea.CreateDate) AS ExpiryDate
			,dea.ExpiryPeriod
			,dea.PaymentDate
			,dea.Borc
			,dea.RecordTypeID
			,dea.CurrencyID
			,Company.ExpiryPeriod AS CompanyExpiryPeriod
			,Company.ExtraExpiryPeriod AS CompanyExtraExpiryPeriod
			/* FIFO sıralama ve ortalama vade için kullanılan vade */
			,IIF(CONVERT(DATE, dea.CreateDate) = CONVERT(DATE, dea.ExpiryDate)
				,DATEADD(DAY, ISNULL(dea.ExpiryPeriod, 0), dea.CreateDate)
				,ISNULL(dea.ExpiryDate, dea.CreateDate)) AS SiraVade
		FROM DealerAccountActivity AS dea
		INNER JOIN Company ON Company.CompanyID = dea.CompanyID
		WHERE dea.CompanyID = @pCompanyID
			AND dea.CurrencyID = @pCurrencyID
			AND dea.Deleted = 0
			AND dea.Alacak = 0' + @YilFiltresi + N'
	)
	,Fifo AS (
		SELECT b.*
			,@ToplamAlacak - SUM(b.Borc) OVER (
				ORDER BY IIF(b.PaymentDate IS NULL, ExpiryDate, 0), b.SiraVade, b.ID
				ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS KalanHavuz
		FROM Borclar AS b
	)'
	SET @SQL += N'
	SELECT f.ID
		,f.CreateDate
		,f.InvoiceNo
		,f.PaymentDate
		,f.RecordTypeID
		,f.CurrencyID
		,f.SiraVade
		/* Ekranda gösterilen tutar: tamamen açık/kapalı ise Borc, kısmen açık ise kalan kısım */
		,CASE WHEN f.KalanHavuz >= 0 THEN f.Borc
			WHEN ABS(f.KalanHavuz) >= f.Borc THEN f.Borc
			ELSE ABS(f.KalanHavuz) END AS Tutar
		/* Ekranda gösterilen vade (mevcut davranış korunmuştur) */
		,IIF(f.ExpiryDate = f.CreateDate
			,DATEADD(DAY, ISNULL(f.ExpiryPeriod, ISNULL(f.CompanyExpiryPeriod, 0)), f.CreateDate)
			,f.ExpiryDate) AS EkranVade
		/* Ek vade: ekrandaki vadenin üzerine firmanın ek vade günü (ExtraExpiryPeriod) eklenir */
		,DATEADD(DAY, ISNULL(f.CompanyExtraExpiryPeriod, 0)
			,IIF(f.ExpiryDate = f.CreateDate
				,DATEADD(DAY, ISNULL(f.ExpiryPeriod, ISNULL(f.CompanyExpiryPeriod, 0)), f.CreateDate)
				,f.ExpiryDate)) AS EkVade
	INTO #Valor
	FROM Fifo AS f
	WHERE ((@pRealizedInvoice = 0 AND f.KalanHavuz < 0) OR (@pRealizedInvoice <> 0 AND f.KalanHavuz >= 0))
		AND (@pStartDate IS NULL OR CAST(f.CreateDate AS DATE) >= CAST(@pStartDate AS DATE))
		AND (@pEndDate IS NULL OR CAST(f.CreateDate AS DATE) <= CAST(@pEndDate AS DATE))
		AND (ISNULL(@pRecordTypeID, 0) = 0 OR f.RecordTypeID = @pRecordTypeID);

	/* 1. sonuç: satırlar */
	SELECT v.Tutar AS Bakiye
		,v.CreateDate
		,v.InvoiceNo
		,v.EkranVade AS ExpiryDate
		,v.EkVade AS ExtraExpiryDate
		,Currency.CurrencyToken
		,Currency.CurrencyCode
		,DealerRecordTypeLanguage.Name AS DealerRecordType
		,ISNULL(DATEDIFF(DAY, ISNULL(v.PaymentDate, GETDATE()), v.EkranVade), 0) AS RowValor
	FROM #Valor AS v
	INNER JOIN Currency ON Currency.CurrencyID = v.CurrencyID
	LEFT JOIN DealerRecordTypeLanguage ON DealerRecordTypeLanguage.DealerRecordTypeID = v.RecordTypeID
		AND DealerRecordTypeLanguage.LanguageCode = @pLanguageCode
	ORDER BY v.SiraVade, v.ID;

	/* 2. sonuç: ortalama vade (gösterilen tutarla ağırlıklı) */
	SELECT DATEDIFF(DAY, GETDATE(), CAST(SUM(CAST(v.SiraVade AS FLOAT) * v.Tutar) / NULLIF(SUM(v.Tutar), 0) AS DATETIME)) AS AveragePaymentPeriod
	FROM #Valor AS v;

	/* 3. sonuç: carinin kullandığı dövizler */
	SELECT DISTINCT dea.CurrencyID AS CurrencyChangedID, Currency.CurrencyCode
	FROM DealerAccountActivity AS dea
	INNER JOIN Currency ON Currency.CurrencyID = dea.CurrencyID
	WHERE dea.Deleted = 0
		AND (@pCompanyID IS NULL OR dea.CompanyID = @pCompanyID)
	UNION
	SELECT DISTINCT dea.CurrencyChangedID, Currency.CurrencyCode
	FROM DealerAccountActivity AS dea
	INNER JOIN Currency ON Currency.CurrencyID = dea.CurrencyChangedID
	WHERE dea.Deleted = 0
		AND (@pCompanyID IS NULL OR dea.CompanyID = @pCompanyID)
		AND (
			@pUserAccountID IS NULL
			OR EXISTS (SELECT 1 FROM UserAccount WHERE UserAccountID = @pUserAccountID AND IsLimitedUser = 0)
			OR dea.CompanyID IN (
				SELECT Customer.CompanyID
				FROM Customer
				INNER JOIN CustomerUserAccount ON CustomerUserAccount.CompanyID = Customer.CompanyID
					AND CustomerUserAccount.UserAccountID = @pUserAccountID)
		);

	/* 4. sonuç: firmanın ek vade günü */
	SELECT ISNULL((
		SELECT Company.ExtraExpiryPeriod
		FROM Company
		WHERE Company.CompanyID = @pCompanyID
	), 0) AS ExtraExpiryPeriod;

	DROP TABLE IF EXISTS #Valor;'

	EXEC sp_executesql @SQL
		,N'@pCompanyID INT, @pCurrencyID INT, @pRealizedInvoice INT, @pStartDate DATETIME, @pEndDate DATETIME, @pRecordTypeID INT, @pLanguageCode VARCHAR(3), @pUserAccountID UNIQUEIDENTIFIER'
		,@pCompanyID = @CompanyID
		,@pCurrencyID = @CurrencyChangeID
		,@pRealizedInvoice = @RealizedInvoice
		,@pStartDate = @StartDate
		,@pEndDate = @EndDate
		,@pRecordTypeID = @RecordTypeID
		,@pLanguageCode = @LanguageCode
		,@pUserAccountID = @UserAccountID
END


/*
	TRANTYPE 52: Vadesi geçmiş açık borçlara göre ortalama ödeme vadesi.
	Bugünden önce vadesi dolmuş ve toplam Alacak ile kapanmamış borçların tutar ağırlıklı ortalama vadesini
	(gün, + firma ek vadesi) hesaplar. Bakiye limitin altındaysa 0 döner.
	ParameterCompany'de 11. bit (2^11) açık firmalar hariç tutulur.
	Dönen sütunlar: AveragePaymentPeriod, BalanceLastMonth, ExpiryPeriod, AccountLimit1
*/
IF @TranType = 52
BEGIN
	SET @CurrencyChangeID = iif(isnull(@CurrencyChangeID, 0) = 0, 1, @CurrencyChangeID)

	IF EXISTS (SELECT name FROM master.dbo.sysdatabases WHERE name = 'UpworkShopproMainV2a')
	BEGIN
		EXEC sp_executesql @MultiYearSql
			,N'@pDBName SYSNAME, @MultiYear INT OUTPUT'
			,@pDBName = @DBName
			,@MultiYear = @retval1 OUTPUT
	END

	SET @MultiYear = isnull(@retval1, 1);

	SET @SQL = N'USE ' + @QDB + N';

	declare @ToplamAlacak decimal(18,2) = (select isnull(sum(Alacak),0) from DealerAccountActivity as deax where deax.CompanyID=@pCompanyID'

	IF @MultiYear = 0
		SET @SQL += N' and year(deax.CreateDate) = year(Getdate()) '
	SET @SQL += N'  )
	'
	SET @SQL += N'
	select
		iif(BalanceLastMonth<=isnull(AccountLimit1,0),
			0
			,DATEDIFF(DAY,GETDATE(),CAST(SUM(VadeXTutar) / SUM(Borc) as datetime)) + ExtraExpiryPeriod
		) AS AveragePaymentPeriod,
		BalanceLastMonth,
		ExpiryPeriod,AccountLimit1
	from (
		select dea.CompanyID,Borc,isnull(nullif(Company.BalanceLastMonth,''''),0) as BalanceLastMonth,isnull(Company.ExpiryPeriod,0) as ExpiryPeriod,Company.AccountLimit1,
			isnull(Company.ExtraExpiryPeriod,0) as ExtraExpiryPeriod,
			ExpiryDate,
			(CAST(CONVERT(datetime,isnull(dea.ExpiryDate,dea.CreateDate)) as float) * Borc) AS VadeXTutar,
			@ToplamAlacak - isnull(sum(Borc) OVER ( Partition by dea.CompanyID Order By ExpiryDate ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW),0) AS FaturadanKalanBakiye
		from DealerAccountActivity as dea
		inner join Company on dea.CompanyID=Company.CompanyID
		where dea.Deleted=0
			and isnull(Company.ParameterCompany,0)&POWER(2,11)<>POWER(2,11)
			AND isnull(dea.ExpiryDate, dea.CreateDate)<GETDATE()
			and dea.Alacak=0 and dea.CompanyID=@pCompanyID and dea.CurrencyID=@pCurrencyID
	'

	IF @MultiYear = 0
		SET @SQL += N' and year(dea.CreateDate) = year(Getdate()) '
	SET @SQL += N'
	) X
	where FaturadanKalanBakiye<0
	group by BalanceLastMonth,ExpiryPeriod,AccountLimit1,ExtraExpiryPeriod
	'

	EXEC sp_executesql @SQL, N'@pCompanyID INT, @pCurrencyID INT'
		,@pCompanyID = @CompanyID
		,@pCurrencyID = @CurrencyChangeID
		/* select @SQL */
END


SET @Year = isnull(@Year, YEAR(getdate()))


/*
	TRANTYPE 62: Cari bakiye / risk / limit özeti.
	Firmanın döviz bazında toplam borç, alacak, irsaliye, çek riski, bekleyen sipariş tutarı ve bakiyesini döner;
	ikinci result set'te kalan kullanılabilir limit (RemainingBalance), ödenmemiş çek, limit ve bekleyen
	sipariş toplamı (OrderTotal) döner. @ParameterOrder'da 23. bit açıksa bekleyen siparişler limitten düşülür.
	Result set 1: BalanceLastMonth, TotalDebit, TotalCredit, WayBillTotal, CheckRisk, Dispatch, Balance, CurrencyToken, TotalPendingOrders, Field1
	Result set 2: RemainingBalance, CheckUnpaid, CurrencyToken, AccountLimit, OrderTotal
	GEREKSİZ: Dinamik SQL içindeki @TotalPendingOrders hiç kullanılmıyor; @TaxOfTotalPendingOrders hesaplanıyor
	(OrderDetail üzerinde ek bir sorgu) ama sonucu hiçbir yerde kullanılmıyor.
*/
IF @Trantype = 62
BEGIN
	SET @SQL = ''
	SET @Prova = ''

	IF EXISTS (SELECT name FROM master.dbo.sysdatabases WHERE name = 'UpworkShopproMainV2a')
	BEGIN
		EXEC sp_executesql @MultiYearSqlActive
			,N'@pDBName SYSNAME, @MultiYear INT OUTPUT'
			,@pDBName = @DBName
			,@MultiYear = @retval1 OUTPUT
	END

	SET @MultiYear = ISNULL(@retval1, 1)

	SET @SQL += N'
USE ' + @QDB + N';

DECLARE @TotalPendingOrders nvarchar(250)
DECLARE @TaxOfTotalPendingOrders nvarchar(250)

SET @TaxOfTotalPendingOrders = (
	SELECT 1 + AVG(OrderDetail.TaxRatio) / 100
	FROM OrderDetail
	INNER JOIN [Order] ON [Order].ID = OrderDetail.OrderID
	WHERE [Order].CompanyID = @pCompanyID
)

IF OBJECT_ID(''tempdb..#PendingOrders'') IS NOT NULL DROP TABLE #PendingOrders;
CREATE TABLE #PendingOrders (
	CurrencyID INT,
	TotalPendingOrders DECIMAL(18,2)
);

INSERT INTO #PendingOrders (CurrencyID, TotalPendingOrders)
SELECT
	O.CurrencyID,
	SUM(
		CAST(
			((OD.Price) * (OD.Quantity - ISNULL(OD.QuantityDelivered, 0)))
			* (od.ExchangePrice)
			* (1 - ISNULL(OD.Discount1, 0) / 100)
			* (1 - ISNULL(OD.Discount2, 0) / 100)
			* (1 - ISNULL(OD.Discount3, 0) / 100)
			* (1 - ISNULL(OD.Discount4, 0) / 100)
			* (1 - ISNULL(OD.Discount5, 0) / 100)
			* (1 - ISNULL(OD.Discount6, 0) / 100)
			* (1 - ISNULL(O.Discount1, 0) / 100)
			* (1 - ISNULL(O.Discount2, 0) / 100)
			* (1 - ISNULL(O.Discount3, 0) / 100)
			* (1 - ISNULL(O.Discount4, 0) / 100)
			* (1 - ISNULL(O.Discount5, 0) / 100)
			* (1 + (OD.TaxRatio / 100))
		AS DECIMAL(18,2))
	)
FROM OrderDetail OD
INNER JOIN [Order] O ON O.ID = OD.OrderID
WHERE
	O.CompanyID = @pCompanyID
	AND O.OrderStatusID not in (5,7,8,9,10,21)
	AND OD.[Close] = 0
	AND OD.Quantity - ISNULL(OD.QuantityDelivered,0) <> 0
GROUP BY O.CurrencyID;

DECLARE @SalePrice DECIMAL(18,6)
DECLARE @CurrencyID INT
DECLARE @Limit DECIMAL(18,6)
DECLARE @CurrencyToken NVARCHAR(4)

SELECT
	@SalePrice = SalePrice,
	@CurrencyID = CurrencyID,
	@Limit = ISNULL(AccountLimit,0),
	@CurrencyToken = Currency.CurrencyToken
FROM Company
INNER JOIN Currency ON Company.CompanyCurrencyID = Currency.CurrencyID
WHERE Company.CompanyID = @pCompanyID
'
	SET @Prova += N'(
SELECT
	ISNULL(SUM(ISNULL(DealerAccountActivity.Borc,0)),0) AS TotalDebit,
	ISNULL(SUM(ISNULL(DealerAccountActivity.Alacak,0)),0) AS TotalCredit,
	CASE
		WHEN Currency.CurrencyID = isnull(Company.CompanyCurrencyID,1)
			THEN iif(Company.BalanceLastMonth='''',0, cast(Company.BalanceLastMonth AS DECIMAL(18, 2)) )
		ELSE 0
	END AS BalanceLastMonth,
	ISNULL(Company.WayBillTotal,0) AS WayBillTotal,
	ISNULL(Company.CheckRisk,0) AS CheckRisk,
	ISNULL(
		CAST(REPLACE(NULLIF(Company.Dispatch, ''''), '','', ''.'') AS DECIMAL(18,2))
	,0) AS Dispatch,
	CAST(Company.AccountLimit * IIF(@CurrencyID = Currency.CurrencyID,1,@SalePrice) AS DECIMAL(18,2)) AS Limit,
	CASE
		WHEN NULLIF((SELECT Dispatch FROM Company WHERE CompanyID = @pCompanyID), '''') IS NULL
			THEN SUM(DealerAccountActivity.Alacak) - SUM(DealerAccountActivity.Borc)
		ELSE
			SUM(DealerAccountActivity.Alacak) - SUM(DealerAccountActivity.Borc)
			+ ISNULL(PO.TotalPendingOrders,0)
			+ ISNULL(
				CAST(REPLACE(NULLIF(Company.Dispatch, ''''), '','', ''.'') AS DECIMAL(18,2))
			,0)
	END AS Balance,
	Currency.CurrencyToken,
	ISNULL(PO.TotalPendingOrders,0) AS TotalPendingOrders,
	Company.Field1,
	Currency.CurrencyID
	,CAST(ISNULL(ChequePaid,''0.00'') AS DECIMAL(18,2)) as CheckUnpaid
FROM DealerAccountActivity
INNER JOIN Company ON Company.CompanyID = DealerAccountActivity.CompanyID
INNER JOIN Currency ON Currency.CurrencyID = DealerAccountActivity.CurrencyID
LEFT JOIN #PendingOrders PO ON PO.CurrencyID = Currency.CurrencyID
WHERE DealerAccountActivity.CompanyID = @pCompanyID
	AND DealerAccountActivity.Deleted = 0 '

	IF @MultiYear = 0
		SET @Prova += N' AND YEAR(DealerAccountActivity.CreateDate) = YEAR(GETDATE()) '
	SET @Prova += N'
GROUP BY
	Company.AccountLimit,
	Company.CheckRisk,
	Company.Dispatch,
	Company.WayBillTotal,
	Currency.CurrencyToken,
	Company.Field1,
	Currency.CurrencyID,
	Currency.SalePrice,
	Company.BalanceLastMonth,
	PO.TotalPendingOrders
	,Company.CompanyCurrencyID
	,ISNULL(ChequePaid,''0.00'')
) AS prova '

	SET @SQL += N'
SELECT
	BalanceLastMonth,
	TotalDebit,
	TotalCredit,
	WayBillTotal,
	CheckRisk,
	Dispatch,
	ISNULL(Balance,0) AS Balance,
	CurrencyToken,
	TotalPendingOrders,
	ISNULL(Field1,0) AS Field1
FROM ' + @Prova + N'

DECLARE @OrderTotal DECIMAL(18,6)

SET @OrderTotal = (
	SELECT ISNULL(CAST(SUM([Order].Total) AS DECIMAL(18,2)),0)
	FROM [Order]
	WHERE [Order].CustomerID = @pCustomerID
		AND [Order].OrderStatusID IN (2,5)
)
'

	IF @ParameterOrder & POWER(2, 23) = POWER(2, 23)
		SET @SQL += N'
SELECT
	ISNULL(
		@Limit - ISNULL(SUM(CheckUnpaid), 0) + SUM(
			CAST(
				ISNULL(Balance,0) / IIF(@CurrencyID <> CurrencyID,@SalePrice,1)
				- ISNULL(TotalPendingOrders,0)
			AS DECIMAL(18,2))
		)
	,0) AS RemainingBalance,
	SUM(CheckUnpaid) AS CheckUnpaid,
	@CurrencyToken AS CurrencyToken,
	@Limit AS AccountLimit,
	@OrderTotal AS OrderTotal
FROM ' + @Prova
	ELSE
		SET @SQL += N'
SELECT
	ISNULL(
		@Limit - ISNULL(SUM(CheckUnpaid), 0) + SUM(
			CAST(
				ISNULL(Balance,0) / IIF(@CurrencyID <> CurrencyID,@SalePrice,1)
			AS DECIMAL(18,2))
		)
	,0) AS RemainingBalance,
	SUM(CheckUnpaid) AS CheckUnpaid,
	@CurrencyToken AS CurrencyToken,
	@Limit AS AccountLimit,
	@OrderTotal AS OrderTotal
FROM ' + @Prova

	EXEC sp_executesql @SQL, N'@pCompanyID INT, @pCustomerID UNIQUEIDENTIFIER'
		,@pCompanyID = @CompanyID
		,@pCustomerID = @CustomerID
END


/*
	TRANTYPE 333: Cari hesap ekstresi (hareket listesi).
	@ListAllSums NULL ise: firmanın yıl bazında hareketleri, devir satırı ve yürüyen bakiyeyle (sayfalı) döner;
	@ListAllSums = 1 ise: firma/döviz bazında toplam borç, alacak, bakiye, kalan limit ve ortalama vade özeti döner.
	Her iki durumda da sonrasında döviz listesi ve yıl listesi, @ParameterMenu bitlerine göre (55: aylık
	borç/alacak pivotu, 56: aylık vade pivotu) ek result set'ler döner; bit kapalıysa boş "select null" döner.
	Kart sahibi, kart no, banka, tarih, kayıt tipi, DBS, tutar aralığı ve kullanıcı yetkisi filtrelerini destekler.

	NOTLAR (DEĞİŞTİRİLMEDİ):
	- @CompanyID NULL gönderilirse @ToplamAlacak tanımı atlanıyor ama kapanış parantezi yine ekleniyor;
	  dinamik SQL sözdizimi hatası verir. Bu hata, tüm firmaların hareketlerinin listelenmesini fiilen
	  engellediği için güvenlik açısından düzeltilmeden bırakıldı.
	- @Year sayısal değilse CAST(@Year AS INT) hata verir (injection riski yok).
	- OFFSET / FETCH değerleri INT'ten metne çevrilerek ekleniyor; INT olduğu için güvenli.
*/
IF @TranType = 333 /* Cari hareketleri getiriyor. Hem front hem adminde aynısı kullanılıyor */
BEGIN
	IF @StartDate IS NULL
	BEGIN
		SET @StartDate = '1900-01-01'
		SET @EndDate = '2030-01-01'
	END

	IF @Page <> 0
	BEGIN
		IF @Page <> 1
			SET @RowStartIndex = @RowEndIndex * @Page - 19
	END

	SET @Year = isnull(@Year, YEAR(getdate()))

	IF EXISTS (SELECT name FROM master.dbo.sysdatabases WHERE name = 'UpworkShopproMainV2a')
	BEGIN
		EXEC sp_executesql @MultiYearSqlActive
			,N'@pDBName SYSNAME, @MultiYear INT OUTPUT'
			,@pDBName = @DBName
			,@MultiYear = @retval1 OUTPUT
	END

	SET @MultiYear = isnull(@retval1, 1);

	SET @SQL = N'declare @MultiYear int;

USE ' + @QDB + N';

declare @Year NVARCHAR(5)=null
'

	IF NOT @CompanyID IS NULL
		SET @SQL += N'
declare @ToplamAlacak decimal(18,2) = (select isnull(sum(Alacak),0) from DealerAccountActivity as deax where deax.CompanyID=@pCompanyID and deax.Deleted=0 and deax.CurrencyId=1	'

	IF @MultiYear = 0
		SET @SQL += N' and year(deax.CreateDate) = year(Getdate()) '

	/* Ana scriptteki @Year değişkeninin integer hali */
	DECLARE @YearInt INT = CAST(@Year AS INT);

	SET @SQL += N'  )

SET @Year = @pYear;

IF NOT EXISTS (
	SELECT TOP 1 1
	FROM DealerAccountActivity
	WHERE CompanyID = @pCompanyID
	  AND CreateDate >= DATEFROMPARTS(@pYear, 1, 1)
	  AND CreateDate < DATEFROMPARTS(@pYear + 1, 1, 1)
)
BEGIN
	SET @Year = CAST((CAST(@Year AS INT) - 1) AS NVARCHAR(20));
END
';

	IF @ListAllSums IS NULL
	BEGIN
		SET @SQL += N'
;
WITH ds AS
(
	select
		CreateDate
		,COUNT(*) OVER () as Count
		,ISNULL(ExpiryDate,CreateDate) as ExpiryDate
		,InvoiceNo
		,Borc
		,Alacak
		,sum(HesapBakiyesiALT) OVER (Order BY CreateDate asc,ID asc ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS ''Bakiye''
		,PaymentID,ID,InvoiceOrderID,CurrencyToken,TypeName,isnull(IsDBS,0) as IsDBS,
		RowDescription
	from (
'

		IF @MultiYear = 1
		BEGIN
			SET @SQL += N'
	select
		DATEADD(dd,-1,DATEADD(yy,-1,DATEADD(yy,DATEDIFF(yy,0,CAST(@Year as date))+1,0))) AS ''CreateDate''
		,DATEADD(dd,-1,DATEADD(yy,-1,DATEADD(yy,DATEDIFF(yy,0,CAST(@Year as date))+1,0))) AS ''ExpiryDate''
		,''Devir'' AS ''InvoiceNo''
		,sum(Borc) AS ''Borc''
		,sum(Alacak) AS ''Alacak''
		,sum(Borc)-sum(Alacak) AS ''HesapBakiyesiALT''
		,0 as PaymentID
		,0 as ID
		,0 as InvoiceOrderID
		,'''' as CurrencyToken
		,''Devir'' as TypeName
		,'''' as RowDescription
		,0 as IsDBS
	from DealerAccountActivity where DealerAccountActivity.Deleted=0 and DATEPART(YEAR,CreateDate)<@Year
	'

			IF (isnull(@IsDBS, 0)) = 1
				SET @SQL += N' and isnull(DealerAccountActivity.IsDBS,0)=1'

			IF (isnull(@IsDBS, 0)) = 2
				SET @SQL += N' and isnull(DealerAccountActivity.IsDBS,0)<>1'

			IF @CompanyID IS NOT NULL
				SET @SQL += N'
	and DealerAccountActivity.CompanyID=@pCompanyID
	'

			IF ISNULL(@CurrencyID, 1) <> 1
				SET @SQL += N' AND CurrencyID=@pCurrencyID '

						/* YENİ: sadece OtherActivity = 1 olan hareketler */
		IF (isnull(@OtherActivity, 0) = 1)
			SET @SQL += N' AND isnull(DealerAccountActivity.OtherActivity,0)=1 ';

			IF @CompanyID IS NOT NULL
				SET @SQL += N'
	having not (sum(Borc)-sum(Alacak)) is null

	union all
'
		END

		SET @SQL += N'
	select
		DealerAccountActivity.CreateDate
		,iif(ExpiryDate = DealerAccountActivity.CreateDate,
			dateadd(day,ISNULL(DealerAccountActivity.ExpiryPeriod,isnull(company.ExpiryPeriod,0) ),DealerAccountActivity.CreateDate),ExpiryDate) as ExpiryDate
		,CASE
			WHEN InvoiceNo IS NOT NULL
			 AND CHARINDEX(''_'', InvoiceNo) > 0
			 AND CHARINDEX(''_'', InvoiceNo, CHARINDEX(''_'', InvoiceNo) + 1) > 0
			THEN
				SUBSTRING(
					InvoiceNo,
					CHARINDEX(''_'', InvoiceNo) + 1,
					CHARINDEX(''_'', InvoiceNo, CHARINDEX(''_'', InvoiceNo) + 1)
						- CHARINDEX(''_'', InvoiceNo) - 1
				)
			ELSE InvoiceNo
		END AS InvoiceNo
		,Borc
		,Alacak
		,Borc-Alacak AS ''HesapBakiyesiALT'',
		isnull(Payment.ID,0) AS PaymentID,DealerAccountActivity.ID,isnull(DealerAccountActivity.InvoiceOrderID,0) as InvoiceOrderID,Currency.CurrencyToken
		,DealerRecordTypeLanguage.Name as TypeName,DealerAccountActivity.RowDescription,DealerAccountActivity.IsDBS
	from DealerAccountActivity
		Inner Join Company on Company.CompanyID=DealerAccountActivity.CompanyID
		LEFT JOIN Payment on DealerAccountActivity.ID = Payment.DealerAccountActivityID AND Payment.PaymentStatus = 1
			/* mustafa payment içerisinde bazı dealeraccountactivityidler aynı geldiği için bu kısım eklendi*/
			AND Payment.CustomerID in (select CustomerID from Customer where CompanyID = Company.CompanyID)
		INNER JOIN Currency on Currency.CurrencyID = DealerAccountActivity.CurrencyID
		INNER Join DealerRecordType on DealerRecordType.ID = DealerAccountActivity.RecordTypeID
		INNER JOIN DealerRecordTypeLanguage on DealerRecordTypeLanguage.DealerRecordTypeID = DealerRecordType.ID
			and DealerRecordTypeLanguage.languageCode=@pLanguageCode
	where DealerAccountActivity.Deleted=0 '

		IF @CompanyID IS NOT NULL
			SET @SQL += N'
	AND DealerAccountActivity.CompanyID=@pCompanyID'

		IF (isnull(@IsDBS, 0)) = 1
			SET @SQL += N' and isnull(DealerAccountActivity.IsDBS,0)=1'

		IF (isnull(@IsDBS, 0)) = 2
			SET @SQL += N' and isnull(DealerAccountActivity.IsDBS,0)<>1'

		/*Müşteri CompanyCurrencyID $ ama tüm cari hareketler TL ise hiç bir hareket listelenmiyor. */
		IF NOT @CurrencyID IS NULL
			SET @SQL += N'   AND DealerAccountActivity.CurrencyID=@pCurrencyID'
		ELSE /* demeki TL varsayılan */
			SET @SQL += N' AND DealerAccountActivity.CurrencyID=isnull(Company.CompanyCurrencyID,1) '

		/* [SQLi] Kart sahibi / kart no / banka filtreleri parametreli */
		IF isnull(@CreditCardHolder, '') <> ''
			SET @SQL += N'   AND CreditCardHolder LIKE N''%'' + @pCreditCardHolder + N''%'''

		IF @BankIDInt IS NOT NULL
			SET @SQL += N'   AND Payment.BankID=@pBankID'

		IF isnull(@CreditCardNumber, '') <> ''
			SET @SQL += N'   AND CreditCardNumber LIKE N''%'' + @pCreditCardNumber + N''%'''

		IF (@StartDate IS NOT NULL)
			SET @SQL += N'  AND Cast(DealerAccountActivity.CreateDate AS Date)>=Cast(@pStartDate as Date) ';

		IF (@EndDate IS NOT NULL)
			SET @SQL += N'  AND Cast(DealerAccountActivity.CreateDate AS Date)<=Cast(@pEndDate as Date) '

		IF (@RecordTypeID IS NOT NULL AND @RecordTypeID <> 0)
			SET @SQL += N' AND DealerAccountActivity.RecordTypeID=@pRecordTypeID ';

		/* YENİ: sadece OtherActivity = 1 olan hareketler */
		IF (isnull(@OtherActivity, 0) = 1)
			SET @SQL += N' AND isnull(DealerAccountActivity.OtherActivity,0)=1 ';

		/* [SQLi] Tutar aralığı filtresi parametreli.
		   Not: eski kodda decimal değer metinle birleştirildiği için bu iki filtre dönüşüm hatası veriyordu. */
		IF (isnull(@ID, 0) = 1 AND cast(isnull(@Borc, 0) AS INT) > 0 AND cast(isnull(@Alacak, 0) AS INT) > 0)
			SET @SQL += N' AND DealerAccountActivity.Borc>=@pBorc AND DealerAccountActivity.Borc<=@pAlacak ';

		IF (isnull(@ID, 0) = 2 AND cast(isnull(@Borc, 0) AS INT) > 0 AND cast(isnull(@Alacak, 0) AS INT) > 0)
			SET @SQL += N' AND DealerAccountActivity.Alacak>=@pBorc AND DealerAccountActivity.Alacak<=@pAlacak ';

		IF NOT @UserAccountID IS NULL
			SET @SQL += N'
		and
		(0=(select IsLimitedUser from UserAccount where IsLimitedUser=0 and UserAccountID=@pUserAccountID)
		 or
		 DealerAccountActivity.CompanyID in (select customer.CompanyID from customer inner join CustomerUserAccount on CustomerUserAccount.CompanyID = Customer.CompanyID
			AND CustomerUserAccount.UserAccountID=@pUserAccountID))
'

		SET @SQL += N' and DATEPART(YEAR,DealerAccountActivity.CreateDate)=@Year

) X

)
Select
	Count,
	cast(CreateDate as date) as CreateDate
	,cast(ExpiryDate as date ) as ExpiryDate
	,InvoiceNo
	,Borc
	,Alacak
	,Bakiye
	,PaymentID,ID,InvoiceOrderID,CurrencyToken,TypeName,
	RowDescription,
	CreateDate as CreateDateOrder,
	IsDBS
from ds order by CreateDateOrder DESC,ID desc
'

		IF @Page <> 0
			SET @SQL += N'	OFFSET ' + CAST(@RowStartIndex AS NVARCHAR) + N'-1 ROWS
		FETCH NEXT (' + CAST(@RowEndIndex AS NVARCHAR) + N') ROWS ONLY '
	END

	IF @ListAllSums = 1
	BEGIN
		SET @SQL += N'

Select DealerAccountActivity.CurrencyID as CurrencyChangedID '
		SET @SQL += N',SUM(isnull(DealerAccountActivity.Borc,0)) As TotalBorc,
	SUM(isnull(DealerAccountActivity.Alacak,0)) As TotalAlacak ,
	SUM(isnull(DealerAccountActivity.Alacak,0)) -SUM(isnull(DealerAccountActivity.Borc,0)) as TotalBakiye
	,Company.AccountLimit
	+
	SUM(isnull(DealerAccountActivity.Alacak,0)) -SUM(isnull(DealerAccountActivity.Borc,0))
	/
	iif( Currency.CurrencyID <> DealerAccountActivity.CurrencyID, Currency.SalePrice, 1)
	'

		IF @ParameterOrder & POWER(2, 23) = POWER(2, 23)
			SET @SQL += N'
	- isnull((SELECT
		ISNULL(SUM(CAST(((Price) * (Quantity - ISNULL(QuantityDelivered, 0))) * (1 - iif(ISNULL(OrderDetail.Discount1, 0) = 0, 0, ISNULL(OrderDetail.Discount1, 0)) / 100) * (1 - iif(ISNULL(OrderDetail.Discount2, 0) = 0, 0, ISNULL(OrderDetail.Discount2, 0)) / 100) * (1 - iif(ISNULL(OrderDetail.Discount3, 0) = 0, 0, ISNULL(OrderDetail.Discount3, 0)) / 100) * (1 - iif(ISNULL(OrderDetail.Discount4, 0) = 0, 0, ISNULL(OrderDetail.Discount4, 0)) / 100) * (1 - iif(ISNULL(OrderDetail.Discount5, 0) = 0, 0, ISNULL(OrderDetail.Discount5, 0)) / 100) * (1 - iif(ISNULL(OrderDetail.Discount6, 0) = 0, 0, ISNULL(OrderDetail.Discount6, 0)) / 100) * (1 - iif(ISNULL([Order].Discount1, 0) = 0, 0, iif(OrderDetail.ProductID IS NULL, 0, ISNULL([Order].Discount1, 0))) / 100) * (1 - iif(ISNULL([Order].Discount2, 0) = 0, 0, iif(OrderDetail.ProductID IS NULL, 0, ISNULL([Order].Discount2, 0))) / 100) * (1 - iif(ISNULL([Order].Discount3, 0) = 0, 0, iif(OrderDetail.ProductID IS NULL, 0, ISNULL([Order].Discount3, 0))) / 100) * (1 - iif(ISNULL([Order].Discount4, 0) = 0, 0, iif(OrderDetail.ProductID IS NULL, 0, ISNULL([Order].Discount4, 0))) / 100) * (1 - iif(ISNULL([Order].Discount5, 0) = 0, 0, iif(OrderDetail.ProductID IS NULL, 0, ISNULL([Order].Discount5, 0))) / 100)*(1+(OrderDetail.TaxRatio/100)) AS decimal(18, 2))),0)
	  FROM orderdetail
	  INNER JOIN [Order]
		ON [Order].ID = OrderDetail.OrderID
	  WHERE orderdetail.Quantity-QuantityDelivered !=0 and [Order].OrderStatusID<>8 and
	  [Order].CompanyID = Company.CompanyID and [OrderDetail].[close]=0),0)
	 '
		SET @SQL += N'
	 As TotalRemainingBalance
	 '
		SET @SQL += N' ,Currency.CurrencyToken '
		SET @SQL += N',Company.CompanyCode as CustomerCode,Company.CompanyName,Company.Phone,Company.Field1,Company.BalanceLastMonth,ISNULL(AP.AveragePaymentPeriod,0) AS AveragePaymentPeriod'
		SET @SQL += N'  from
DealerAccountActivity
  Inner join Company on Company.CompanyID=DealerAccountActivity.CompanyID and isnull(Company.Active,1)=1
  INNER JOIN Currency on Currency.CurrencyID = DealerAccountActivity.CurrencyID
			LEFT JOIN
			(
				SELECT
					T.CompanyID,
					DATEDIFF(
						DAY,
						GETDATE(),
						CAST(SUM(T.VadeXTutar) / NULLIF(SUM(T.Borc),0) AS datetime)
					) AS AveragePaymentPeriod
				FROM
				(
					SELECT
						dea.CompanyID,
						dea.Borc,
						(
							CAST(
								IIF(
									CONVERT(date, dea.CreateDate)=CONVERT(date, dea.ExpiryDate),
									DATEADD(
										DAY,
										ISNULL(dea.ExpiryPeriod,ISNULL(company.ExpiryPeriod,0)),
										dea.CreateDate
									),
									ISNULL(dea.ExpiryDate,dea.CreateDate)
								) AS float
							) * dea.Borc
						) AS VadeXTutar,
						Toplam.ToplamAlacak
						-
						ISNULL(
							SUM(dea.Borc) OVER
							(
								PARTITION BY dea.CompanyID
								ORDER BY ISNULL(dea.ExpiryDate,dea.CreateDate)
								ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
							),
						0) AS FaturadanKalanBakiye
					FROM DealerAccountActivity dea
					INNER JOIN Company
						ON Company.CompanyID = dea.CompanyID
					INNER JOIN
					(
						SELECT
							CompanyID,
							CurrencyID,
							SUM(Alacak) AS ToplamAlacak
						FROM DealerAccountActivity
						WHERE Deleted=0
						GROUP BY CompanyID,CurrencyID
					) Toplam
						ON Toplam.CompanyID=dea.CompanyID
					   AND Toplam.CurrencyID=dea.CurrencyID
					WHERE
						dea.Deleted=0
						AND dea.Alacak=0
				) T
				WHERE T.FaturadanKalanBakiye<0
				GROUP BY T.CompanyID
			) AP
			ON AP.CompanyID = Company.CompanyID
		'

		SET @SQL += N' where DealerAccountActivity.Deleted=0 '

		IF @MultiYear = 0
			SET @SQL += N' and year(DealerAccountActivity.CreateDate) = @Year '

		IF NOT @CurrencyID IS NULL
			SET @SQL += N'   AND DealerAccountActivity.CurrencyID=@pCurrencyID'
		ELSE /* demeki TL varsayılan */
			SET @SQL += N' AND DealerAccountActivity.CurrencyID=isnull(Company.CompanyCurrencyID,1) '

		IF NOT @UserAccountID IS NULL
			SET @SQL += N'
		and
		(0=(select IsLimitedUser from UserAccount where IsLimitedUser=0 and UserAccountID=@pUserAccountID)
		 or
		 Company.CompanyID in (select customer.CompanyID from customer inner join CustomerUserAccount on CustomerUserAccount.CompanyID = Customer.CompanyID
			AND CustomerUserAccount.UserAccountID=@pUserAccountID))
'

		SET @SQL += N'  Group By DealerAccountActivity.CurrencyID ,Currency.CurrencyToken, Company.AccountLimit, Currency.CurrencyID,Currency.SalePrice, Company.CompanyID '
		SET @SQL += N',Company.CompanyCode,Company.CompanyName,Company.Phone,Company.Field1,Company.BalanceLastMonth,AP.AveragePaymentPeriod  order by SUM(ISNULL(DealerAccountActivity.Alacak, 0)) - SUM(ISNULL(DealerAccountActivity.Borc, 0))  asc '
	END

	SET @SQL += N'
	select distinct * from
	(
		SELECT DISTINCT DealerAccountActivity.CurrencyID as CurrencyChangedID, Currency.CurrencyCode
		FROM DealerAccountActivity INNER JOIN
			Currency ON DealerAccountActivity.CurrencyID = Currency.CurrencyID
		Where DealerAccountActivity.Deleted=0  '

	IF @CompanyID IS NOT NULL
		SET @SQL += N'
		AND DealerAccountActivity.CompanyID=@pCompanyID'

	SET @SQL += N'
		union
		SELECT DISTINCT DealerAccountActivity.CurrencyChangedID, Currency.CurrencyCode
		FROM DealerAccountActivity INNER JOIN
			Currency ON DealerAccountActivity.CurrencyChangedID = Currency.CurrencyID
		Where DealerAccountActivity.Deleted=0    '

	IF NOT @UserAccountID IS NULL
		SET @SQL += N'
		and
		(0=(select IsLimitedUser from UserAccount where IsLimitedUser=0 and UserAccountID=@pUserAccountID)
		 or
		 DealerAccountActivity.CompanyID in (select customer.CompanyID from customer inner join CustomerUserAccount on CustomerUserAccount.CompanyID = Customer.CompanyID
			AND CustomerUserAccount.UserAccountID=@pUserAccountID))
'

	IF @CompanyID IS NOT NULL
		SET @SQL += N'
		AND DealerAccountActivity.CompanyID=@pCompanyID'

	SET @SQL += N'
	) as tbl
	'
	SET @SQL += N' SELECT DISTINCT Year(CreateDate) as years FROM DealerAccountActivity Where DealerAccountActivity.Deleted=0 AND CreateDate IS NOT NULL   '

	IF @CompanyID IS NOT NULL
		SET @SQL += N'
	AND DealerAccountActivity.CompanyID=@pCompanyID'

	SET @SQL += N'
	ORDER BY years DESC '

	IF (@ListAllSums IS NULL AND @ParameterMenu & POWER(CONVERT(BIGINT, 2), 55) = POWER(CONVERT(BIGINT, 2), 55))
	BEGIN
		SET @SQL += N'SELECT [Type],[YEAR],January as Month1,February as Month2,March as Month3,April as Month4,May as Month5,June as Month6,July as Month7,August as Month8,September as Month9,October as Month10,November as Month11,December as Month12, '

		IF @Multiyear = 1
			SET @SQL += N'  (select sum(Alacak) from DealerAccountActivity where DealerAccountActivity.Deleted=0 and DATEPART(YEAR,CreateDate)<@Year and CompanyID=@pCompanyID) as Devir '
		ELSE
			SET @SQL += N' 0 as Devir '

		SET @SQL += N' FROM (SELECT ''1'' as [Type], YEAR(CreateDate) [Year],
			DATENAME(MONTH, CreateDate) [Month],
			sum(Alacak) as [Sales Count]
		FROM DealerAccountActivity
		where 1=1
		'

		IF (@Year <> 0)
			SET @SQL += N' and YEAR(CreateDate)= @Year '

		IF @CompanyID IS NOT NULL
			SET @SQL += N'
		AND CompanyID=@pCompanyID'

		SET @SQL += N' GROUP BY'

		IF (@Year <> 0)
			SET @SQL += N'     YEAR(CreateDate), '

		SET @SQL += N'      DATENAME(MONTH, CreateDate)
		'
		SET @SQL += N'	  ) AS MontlySalesData
PIVOT( SUM([Sales Count])
	FOR Month IN ([January],[February],[March],[April],[May],
	[June],[July],[August],[September],[October],[November],
	[December], Devir)) AS MNamePivot
	union

SELECT [Type],[YEAR],January as Month1,February as Month2,March as Month3,April as Month4,May as Month5,June as Month6,July as Month7,August as Month8,September as Month9,October as Month10,November as Month11,December as Month12,'

		IF @Multiyear = 1
			SET @SQL += N'  (select sum(Borc) from DealerAccountActivity where DealerAccountActivity.Deleted=0 and DATEPART(YEAR,CreateDate)<@Year and CompanyID=@pCompanyID) as Devir '
		ELSE
			SET @SQL += N' 0 as Devir '

		SET @SQL += N' FROM (SELECT ''0'' as [Type], YEAR(CreateDate) [Year],
			DATENAME(MONTH, CreateDate) [Month],
			sum(Borc) as [Sales Count]
		FROM DealerAccountActivity
		where 1=1
		'

		IF (@Year <> 0)
			SET @SQL += N' and YEAR(CreateDate)= @Year '

		IF @CompanyID IS NOT NULL
			SET @SQL += N'
		AND CompanyID=@pCompanyID'

		SET @SQL += N' GROUP BY'

		IF (@Year <> 0)
			SET @SQL += N'     YEAR(CreateDate), '

		SET @SQL += N'      DATENAME(MONTH, CreateDate)
		'
		SET @SQL += N'	  ) AS MontlySalesData
PIVOT( SUM([Sales Count])
	FOR Month IN ([January],[February],[March],[April],[May],
	[June],[July],[August],[September],[October],[November],
	[December],Devir)) AS MNamePivot
	'
	END
	ELSE
		SET @SQL += N' select null where 1=0 '

	SET @SQL1 = N''

	IF (@ListAllSums IS NULL AND @ParameterMenu & POWER(CONVERT(BIGINT, 2), 56) = POWER(CONVERT(BIGINT, 2), 56))
	BEGIN
		SET @SQL1 = N'
	SELECT [Type],
		[YEAR],
		January AS Month1,
		February AS Month2,
		March AS Month3,
		April AS Month4,
		May AS Month5,
		June AS Month6,
		July AS Month7,
		August AS Month8,
		September AS Month9,
		October AS Month10,
		November AS Month11,
		December AS Month12,
		0 as Devir
	FROM
	(SELECT ''0'' AS [Type],
		YEAR(ExpiryDate) [Year],
		DATENAME(MONTH, ExpiryDate) [Month],
		sum(CASE WHEN ABS(Bakiye)>=Borc THEN Borc ELSE ABS(Bakiye)END) AS [Sales Count]
	FROM
	(select dea.ID,dea.CompanyID
		,dea.Borc
		,datediff(day,ISNULL(dea.PaymentDate,GETDATE()),DATEADD(day,ISNULL(dea.ExpiryPeriod,0),isnull(dea.ExpiryDate,dea.CreateDate-1))) AS RowValor
		,Currency.CurrencyToken
		,Currency.CurrencyCode
		,DealerRecordType.DealerRecordTypeCode
		,DATEADD(day,ISNULL(dea.ExpiryPeriod,0),isnull(dea.ExpiryDate,dea.CreateDate)) AS ExpiryDate
		,dea.CreateDate
		,dea.InvoiceNo
		,@ToplamAlacak
		-
		ISNULL(SUM(Borc) OVER (Order by ExpiryDate ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW),0) AS Bakiye
	from dealeraccountactivity as dea
	LEFT JOIN InvoiceOrder on InvoiceOrder.ID=dea.InvoiceOrderID and InvoiceOrder.CompanyID=@pCompanyID
	INNER JOIN Currency on Currency.CurrencyID = dea.CurrencyID
	Left Join DealerRecordType on DealerRecordType.ID = dea.RecordTypeID
	INNER JOIN DealerRecordTypeLanguage on DealerRecordTypeLanguage.DealerRecordTypeID = DealerRecordType.ID and DealerRecordTypeLanguage.languageCode=@pLanguageCode
	where dea.CompanyID=@pCompanyID and Alacak=0 and Deleted=0 and dea.CurrencyID=1
	'

		IF @MultiYear = 0
			SET @SQL1 += N' and year(dea.CreateDate) = year(Getdate()) '

		SET @SQL1 += N'
	) X where X.Bakiye<0
	GROUP BY YEAR(ExpiryDate),
		DATENAME(MONTH, ExpiryDate) ) AS MontlySalesData PIVOT(SUM([Sales Count])
		FOR MONTH IN ([January], [February], [March], [April], [May], [June], [July], [August], [September], [October], [November], [December])) AS MNamePivot
	'
	END
	ELSE
		SET @SQL1 += N' select null where 1=0 '

	DECLARE @SQL333 NVARCHAR(MAX) = @SQL + @SQL1

	EXEC sp_executesql @SQL333
		,N'@pCompanyID INT, @pCurrencyID INT, @pYear INT, @pLanguageCode VARCHAR(3), @pCreditCardHolder NVARCHAR(100),
		   @pCreditCardNumber NVARCHAR(100), @pBankID INT, @pStartDate DATETIME, @pEndDate DATETIME, @pRecordTypeID INT,
		   @pBorc DECIMAL(18,2), @pAlacak DECIMAL(18,2), @pUserAccountID UNIQUEIDENTIFIER'
		,@pCompanyID = @CompanyID
		,@pCurrencyID = @CurrencyID
		,@pYear = @YearInt
		,@pLanguageCode = @LanguageCode
		,@pCreditCardHolder = @CreditCardHolder
		,@pCreditCardNumber = @CreditCardNumber
		,@pBankID = @BankIDInt
		,@pStartDate = @StartDate
		,@pEndDate = @EndDate
		,@pRecordTypeID = @RecordTypeID
		,@pBorc = @Borc
		,@pAlacak = @Alacak
		,@pUserAccountID = @UserAccountID
	/* select @SQL333 */
END


/*
	TRANTYPE 11: Payment tablosuna ödeme kaydı ekleme.
	Verilen tarih, tutar, ödeme yöntemi, açıklama ve referans no ile PaymentStatus = 4, BankID = -1 olan bir
	ödeme satırı ekler; POS yönetimi olarak BankID = 119 ve 1 aylık oran kaydı kullanılır.
	Dönen değer: eklenen kaydın ID'si (SCOPE_IDENTITY, isimsiz tek sütun).
	NOTLAR (DEĞİŞTİRİLMEDİ):
	- PosManagementRatio'da BankID=119 ve Month=1 olan birden fazla kayıt varsa alt sorgu hata verir.
	- @CustomerID'nin çağıran kullanıcıya ait olduğu kontrol edilmiyor; uygulama tarafında doğrulanmalı.
*/
IF @TranType = 11
BEGIN
	IF @UserAccountID IS NULL
		SET @UserAccountID = '00000000-0000-0000-0000-000000000000'

	/* [SQLi] Tarih, açıklama ve referans no artık parametre */
	SET @SQL = N'
	declare @PosManagementIDs int
	set @PosManagementIDs=(select PosManagementID from ' + @QDB + N'.dbo.PosManagementRatio where BankID=119 and Month=1)

	INSERT INTO ' + @QDB + N'.dbo.Payment
		(PaymentDate,CustomerID,CurrencyID,PaymentStatus,TaxInTotalPrice,PaymentMethodID,ExchangePrice,TransferDiscount,PaymentDescription,UserAccountID,BankID,PosMonth,PosManagementID,PaymentReferenceNo,RecordTypeID)
	VALUES (convert(date, @pCreateDate, 103), @pCustomerID, @pCurrencyID, 4, @pAlacak, @pPaymentMethod, @pExchangePrice, 0.00,
		ISNULL(@pRowDescription, N''''), @pUserAccountID, -1, 1, @PosManagementIDs, @pInvoiceNo, @pRecordTypeID)

	Select SCOPE_IDENTITY()'

	/* Eski kod: convert(CHAR(10), @CreateDate, 103) -> metnin ilk 10 karakteri; nullif(@PaymentMethod,'') -> 0 ise 1 */
	DECLARE @T11CreateDate NVARCHAR(10) = CONVERT(NCHAR(10), @CreateDate),
	        @T11Alacak DECIMAL(18,2) = ISNULL(@Alacak, 0),
	        @T11PaymentMethod INT = ISNULL(NULLIF(@PaymentMethod, 0), 1)

	EXEC sp_executesql @SQL
		,N'@pCreateDate NVARCHAR(10), @pCustomerID UNIQUEIDENTIFIER, @pCurrencyID INT, @pAlacak DECIMAL(18,2), @pPaymentMethod INT,
		   @pExchangePrice DECIMAL(18,4), @pRowDescription NVARCHAR(100), @pUserAccountID UNIQUEIDENTIFIER, @pInvoiceNo NVARCHAR(250), @pRecordTypeID INT'
		,@pCreateDate = @T11CreateDate
		,@pCustomerID = @CustomerID
		,@pCurrencyID = @CurrencyID
		,@pAlacak = @T11Alacak
		,@pPaymentMethod = @T11PaymentMethod
		,@pExchangePrice = @ExchangePrice
		,@pRowDescription = @RowDescription
		,@pUserAccountID = @UserAccountID
		,@pInvoiceNo = @InvoiceNo
		,@pRecordTypeID = @RecordTypeID
		/* select @sql */
END


/*
mustafa
jira linki : https://b2bstore.atlassian.net/browse/SQL-7
confluence linki : https://b2bstore.atlassian.net/wiki/spaces/production/pages/656277509/_DealerProcAccountActivity+05+06+2025
taksit kısıtlama buraya geliyor
*/
/*
	TRANTYPE 511: Taksit kısıtlama kontrolü.
	Firmanın (ek vade dahil) vadesi geçmiş ve kapanmamış borcu var mı bakar.
	Dönen değer: 0 = vadesi geçmiş açık borç yok (taksit serbest), 1 = var (taksit kısıtlanmalı). İsimsiz tek sütun.
	NOT: Kontrol "sum(@@ROWCOUNT)" ile yapılıyor; önceki DECLARE @@ROWCOUNT'u 1 yaptığı için toplam satır
	sayısına eşit oluyor ve doğru çalışıyor (test ile doğrulandı). Ancak araya yeni bir ifade eklenirse
	kırılır; COUNT(*) veya EXISTS kullanılması önerilir. Değiştirilmedi.
*/
IF @Trantype = 511
BEGIN
	SET @CurrencyChangeID = iif(isnull(@CurrencyChangeID, 0) = 0, 1, @CurrencyChangeID)

	/* GEREKSİZ: @RowStartIndex hesaplanıyor ama bu blokta sayfalama yok, hiç kullanılmıyor. */
	IF @Page <> 0
	BEGIN
		IF @Page <> 1
			SET @RowStartIndex = @RowEndIndex * @Page - 19
	END

	IF EXISTS (SELECT name FROM master.dbo.sysdatabases WHERE name = 'UpworkShopproMainV2a')
	BEGIN
		EXEC sp_executesql @MultiYearSql
			,N'@pDBName SYSNAME, @MultiYear INT OUTPUT'
			,@pDBName = @DBName
			,@MultiYear = @retval1 OUTPUT
	END

	SET @MultiYear = isnull(@retval1, 1);

	SET @SQL = N'USE ' + @QDB + N';

	declare @ToplamAlacak decimal(18,2) = (select isnull(sum(Alacak),0) from DealerAccountActivity as deax where deax.CompanyID=@pCompanyID and deax.Deleted=0 and deax.CurrencyId=@pCurrencyID'
	/* sergen ekledi sabit currency 1 geliyordu dolar kullanan gernazda problem oldu dinamik aldı. */

	IF @MultiYear = 0
		SET @SQL += N' and year(deax.CreateDate) = year(Getdate()) '
	SET @SQL += N'  ) '

	/* Firmanın ek vade günü: vade tarihinin üzerine eklenir */
	SET @SQL += N'
	declare @ExtraExpiryPeriod int = ISNULL((select Company.ExtraExpiryPeriod from Company where Company.CompanyID=@pCompanyID), 0)
	'

	SET @SQL += N'
	if (isnull((
		select
			sum(@@ROWCOUNT) as "rowcount"
		from (
			select dea.ID,dea.CompanyID
				,dea.Borc
				,datediff(DAY, ISNULL(dea.PaymentDate, GETDATE()),
					DATEADD(DAY, @ExtraExpiryPeriod,
						iif(CONVERT(date, dea.CreateDate)=CONVERT(date, isnull(dea.ExpiryDate,dea.CreateDate)), DATEADD(DAY, ISNULL(dea.ExpiryPeriod, 0), dea.CreateDate-1),
						dea.ExpiryDate)
					)
				) AS RowValor
				,Currency.CurrencyToken
				,Currency.CurrencyCode
				,DealerRecordType.DealerRecordTypeCode
				,iif(CONVERT(date, dea.CreateDate)=CONVERT(date, dea.ExpiryDate), DATEADD(DAY, ISNULL(dea.ExpiryPeriod, 0), isnull(dea.CreateDate, dea.ExpiryDate)), isnull(dea.ExpiryDate, dea.CreateDate)) AS ExpiryDate
				,dea.CreateDate
				,dea.InvoiceNo
				,@ToplamAlacak
				-
				ISNULL(SUM(Borc) OVER (Order by
					iif(CONVERT(date, dea.CreateDate)=CONVERT(date, dea.ExpiryDate), DATEADD(DAY, ISNULL(dea.ExpiryPeriod, 0), isnull(dea.CreateDate, dea.ExpiryDate)), isnull(dea.ExpiryDate, dea.CreateDate))
					ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW),0) AS Bakiye
			from dealeraccountactivity as dea
			LEFT JOIN InvoiceOrder on InvoiceOrder.ID=dea.InvoiceOrderID and InvoiceOrder.CompanyID=@pCompanyID
			INNER JOIN Currency on Currency.CurrencyID = dea.CurrencyID
			Left Join DealerRecordType on DealerRecordType.ID = dea.RecordTypeID
			INNER JOIN DealerRecordTypeLanguage on DealerRecordTypeLanguage.DealerRecordTypeID = DealerRecordType.ID and DealerRecordTypeLanguage.languageCode=@pLanguageCode
			where dea.CompanyID=@pCompanyID and Alacak=0 and Deleted=0 and dea.CurrencyID=@pCurrencyID
	'

	IF @MultiYear = 0
		SET @SQL += N' and year(dea.CreateDate) = year(Getdate()) '
	SET @SQL += N'
		) X where X.Bakiye < 0 and RowValor < 0
	),0)) =0 begin select 0 end else begin select 1 end
	'

	/* [SQLi] belgelenmemiş sp_sqlexec yerine parametreli sp_executesql */
	EXEC sp_executesql @SQL, N'@pCompanyID INT, @pCurrencyID INT, @pLanguageCode VARCHAR(3)'
		,@pCompanyID = @CompanyID
		,@pCurrencyID = @CurrencyChangeID
		,@pLanguageCode = @LanguageCode
		/* select @SQL */
END

/*
	TRANTYPE 63: Firmanın hareketlerinde kullanılan kayıt tipleri listesi.
	Firmanın DealerAccountActivity kayıtlarında geçen kayıt tiplerini seçilen dilde, ada göre sıralı döner
	(ekstre ekranındaki kayıt tipi filtresi için).
	Dönen sütunlar: DealerRecordTypeID, Name
*/
IF @Trantype = 63
BEGIN
	SET @SQL = N'
	USE ' + @QDB + N';
	SELECT DealerRecordTypeLanguage.DealerRecordTypeID, DealerRecordTypeLanguage.Name
	FROM DealerRecordType
	INNER JOIN DealerRecordTypeLanguage
		ON DealerRecordTypeLanguage.DealerRecordTypeID = DealerRecordType.ID
		AND DealerRecordTypeLanguage.LanguageCode = @pLanguageCode
	WHERE EXISTS (
		SELECT 1
		FROM DealerAccountActivity daa
		WHERE daa.RecordTypeID = DealerRecordType.ID
		  AND daa.CompanyID = @pCompanyID
	)
	ORDER BY DealerRecordTypeLanguage.Name ASC
	'

	EXEC sp_executesql @SQL, N'@pLanguageCode VARCHAR(3), @pCompanyID INT'
		,@pLanguageCode = @LanguageCode
		,@pCompanyID = @CompanyID
	/* SELECT @SQL */
END
GO
