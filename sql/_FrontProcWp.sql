SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO
/* WhatsApp: telefondan cari bulma (son 10 hane). ErrCode: 0 bulundu, 1 yok, 2 birden fazla, 3 gecersiz */
/* ==================================================================================================
   GÜVENLİK İNCELEMESİ - _FrontProcWp
   SQL injection açığı bulunamadı:
     @DBName      : QUOTENAME ile ekleniyor (güvenli).
     @PhoneNumber : sadece 0-9 rakamları alınıyor, son 10 hane @Key olarak sp_executesql PARAMETRESİ ile gidiyor.
   Kod mantığına ve dönen kolonlara dokunulmadı; sadece açıklama notları eklendi.
   NOT (yetkilendirme): Telefon numarasını bilen herkes müşterinin e-posta, firma, cari kodu gibi bilgilerini alabilir.
        @PhoneNumber mutlaka doğrulanmış WhatsApp webhook'undan (gönderen numara) gelmeli, kullanıcı girdisinden değil.
   NOT: @DBName köşeli parantezli verilirse ([b2bxxx]) QUOTENAME çift parantez üretir ve "veritabanı yok" hatası
        alınır. Uygulama parantezsiz ad göndermeli.
   ================================================================================================== */

ALTER PROCEDURE [dbo].[_FrontProcWp]
	@DBName       SYSNAME
	,@Trantype    INT
	,@PhoneNumber NVARCHAR(50) = NULL
AS
BEGIN
	SET NOCOUNT ON;

	/* TranType 1 : Telefon numarasının son 10 hanesine göre aktif ve silinmemiş cariyi bulur.
	   ErrCode 3 = 10 haneden az rakam, 1 = bulunamadı, 2 = birden fazla cari eşleşti,
	   0 = tek eşleşme (cari + firma para birimi bilgileri döner). */
	IF @Trantype = 1
	BEGIN
		/* Numaradaki rakam dışı tüm karakterler atılıyor (bu yüzden @Key injection'a kapalı). */
		DECLARE @Digits NVARCHAR(50) = N'', @i INT = 1, @ch NCHAR(1);
		WHILE @i <= LEN(ISNULL(@PhoneNumber, N''))
		BEGIN
			SET @ch = SUBSTRING(@PhoneNumber, @i, 1);
			IF @ch LIKE N'[0-9]' SET @Digits += @ch;
			SET @i += 1;
		END

		IF LEN(@Digits) < 10
		BEGIN
			SELECT 3 AS ErrCode;
			RETURN;
		END

		DECLARE @Key NVARCHAR(10) = RIGHT(@Digits, 10);

		/* NOT (performans): WHERE'deki RIGHT(REPLACE(...)) indeks kullanamaz, Customer tablosunu tamamen tarar.
		   Ayrıca DB'deki numarada '/' gibi listede olmayan karakterler varsa eşleşme kaçabilir.
		   Kalıcı çözüm: Customer'a temizlenmiş numaranın son 10 hanesini tutan indeksli hesaplanmış kolon. */
		DECLARE @SQL NVARCHAR(MAX) = N'
			USE ' + QUOTENAME(@DBName) + N';

			SELECT
				c.ID, c.CustomerID, c.FirstName, c.LastName, c.CompanyName, c.Email, c.PhoneNumber,
				c.CompanyID, c.CustomerGroupID, c.CustomerGroupIDs, c.PlatformID,
				ISNULL(c.ParameterSoftware, 0) AS ParameterSoftware, c2.CompanyCurrencyID
			INTO #Match
			FROM Customer (NOLOCK) c
			INNER JOIN Company c2 (NOLOCK) ON c.CompanyID = c2.CompanyID
			WHERE
				c.Deleted = 0
				AND c.Active = 1
				AND RIGHT(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(
					c.PhoneNumber, N'' '', N''''), N''+'', N''''), N''('', N''''), N'')'', N''''), N''-'', N''''), N''.'', N''''), 10) = @Key;

			DECLARE @Count INT = @@ROWCOUNT;

			IF @Count = 1
				SELECT 0 AS ErrCode, * FROM #Match;
			ELSE
				SELECT CASE WHEN @Count = 0 THEN 1 ELSE 2 END AS ErrCode;
		';

		EXEC sp_executesql @SQL, N'@Key NVARCHAR(10)', @Key = @Key;
		RETURN;
	END

	/* GEREKSİZ: TranType 1 yukarıda RETURN ile çıkıyor; bu satıra sadece tanımsız TranType'larda gelinir
	   (o durumda prosedür hiçbir şey döndürmez). Zararsız olduğu için bırakıldı. */
	SET NOCOUNT OFF;
END
GO
